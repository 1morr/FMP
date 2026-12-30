// 在副本上演練升級：逐欄比對、升到一半失敗、較新的版本，與 10,000 筆時的速度。
// IN 是 upgrade_1_make_old.dart 建的 old.sqlite，只讀；OUT 放副本。
import 'dart:io';

import 'package:drift/drift.dart' show GeneratedDatabase, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/chart_store.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/domain/track.dart';

import '../../../app/test/drift/app_database/generated/schema_v6.dart' as v6;

const tables = [
  'queue_entries',
  'queue_states',
  'search_history_entries',
  'setting_entries',
  'chart_snapshots',
  'chart_entries',
];

void main() {
  final out = Directory(Platform.environment['OUT']!);
  final source = File('${Platform.environment['IN']!}/old.sqlite');
  late Log log;
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    log = await Log.open(
      Directory('${out.path}/logs'),
      minimumLevel: LogLevel.debug,
    );
  });
  tearDownAll(() => log.close());

  File copy(String name) {
    final file = File('${out.path}/$name.sqlite')
      ..writeAsBytesSync(source.readAsBytesSync());
    return file;
  }

  Future<Map<String, List<Map<String, Object?>>>> dump(
    GeneratedDatabase db,
  ) async => {
    for (final table in tables)
      table: [
        for (final row in await db.customSelect('SELECT * FROM $table').get())
          {...row.data},
      ],
  };

  test('every old column is the same after the upgrade', () async {
    final file = copy('upgraded');
    final old = v6.DatabaseAtV6(NativeDatabase(file));
    final before = await dump(old);
    await old.close();

    final storage = await openStorage(file, log);
    final db = storage.database!;
    expect(storage.notice, isNull);
    expect(await db.storedSchemaVersion(), 7);
    final after = await dump(db);
    for (final table in tables) {
      expect(after[table], hasLength(before[table]!.length));
      for (final (i, row) in after[table]!.indexed) {
        if (table == 'queue_entries') {
          for (final added in ['play_count', 'part_count', 'url']) {
            expect(row.containsKey(added), isTrue);
            expect(row.remove(added), isNull);
          }
        }
        expect(row, before[table]![i]);
      }
      print('$table: ${before[table]!.length} rows, every old column equal');
    }
    final saved = storage.saved!;
    expect(saved.queue.entries, hasLength(40));
    expect(saved.queue.currentIndex, 7);
    expect(saved.position, const Duration(seconds: 83));
    expect(saved.temporary!.group, hasLength(2));
    expect(saved.temporary!.index, 1);
    expect(storage.recent, isEmpty);
    expect((await ChartStore(db).load())['bilibili']!.tracks, hasLength(20));
    await db.close();
  });

  test('failing part way leaves the file as it was, and it still opens in the '
      'old version', () async {
    final file = copy('failed');
    var old = v6.DatabaseAtV6(NativeDatabase(file));
    await old.customStatement(
      'CREATE INDEX play_history_track ON queue_entries (title)',
    );
    final before = await dump(old);
    await old.close();
    final bytes = file.readAsBytesSync();

    final failed = await openStorage(file, log);
    expect(failed.database, isNull);
    expect(file.readAsBytesSync(), bytes);
    old = v6.DatabaseAtV6(NativeDatabase(file));
    expect(await dump(old), before);
    await old.customStatement('DROP INDEX play_history_track');
    await old.close();
    final again = await openStorage(file, log);
    expect(again.saved!.queue.entries, hasLength(40));
    await again.database!.close();
    print(
      'failed part way: file unchanged, old version reads it, '
      'the next try upgrades it',
    );
  });

  test('10,000 plays: how long a write and the read take', () async {
    final db = AppDatabase.open(File('${out.path}/full.sqlite'));
    await db.customStatement('''
      WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 10000)
      INSERT INTO play_history_entries
        (played_at, plugin_id, track_id, title, author, duration_ms, cover_url,
         cover_large_url, play_count, part_count, url)
      SELECT i, 'bilibili', 'BV1fake' || (i % 3000),
        '假的歌 ' || i || ' 一首標題有點長、用來看排版會不會截斷的歌', '作者 ' || i,
        180000, 'https://img.example.com/' || i || '@320w.webp',
        'https://img.example.com/' || i || '@1080w.webp', i, 1,
        'https://www.example.com/video/' || i FROM n''');
    final store = PlayHistoryStore(db);
    List<int> times = [];
    for (var i = 0; i < 300; i++) {
      final watch = Stopwatch()..start();
      await store.record(
        Track(
          ref: TrackRef(pluginId: 'bilibili', trackId: 'new$i'),
          title: '新的假歌 $i',
          author: '作者',
        ),
        DateTime.now(),
      );
      times.add(watch.elapsedMicroseconds);
    }
    times.sort();
    String ms(int us) => (us / 1000).toStringAsFixed(2);
    print(
      'write at 10,000 rows, 300 times: median ${ms(times[150])} ms, '
      'p99 ${ms(times[297])} ms, max ${ms(times.last)} ms',
    );
    times = [];
    for (var i = 0; i < 100; i++) {
      final watch = Stopwatch()..start();
      expect(await store.recent(8), hasLength(8));
      times.add(watch.elapsedMicroseconds);
    }
    times.sort();
    print(
      'read the latest 8, 100 times: median ${ms(times[50])} ms, '
      'max ${ms(times.last)} ms',
    );
    final count = await db
        .customSelect('SELECT COUNT(*) AS n FROM play_history_entries')
        .getSingle();
    expect(count.read<int>('n'), 10000);
    await db.close();
    print(
      'rows kept 10000, file '
      '${(File('${out.path}/full.sqlite').lengthSync() / 1e6).toStringAsFixed(1)} MB',
    );
  });
}
