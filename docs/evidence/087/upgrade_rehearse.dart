// 演練 schema 7 升 8：用第 7 版的表建一份假資料，升級後逐欄比對；升到一半失敗；
// 快取表壞掉時 App 還開得起來。資料全是假的。跑法見 README.md。
import 'dart:io';

import 'package:drift/drift.dart' show GeneratedDatabase, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/core/log/log.dart';

import '../../../app/test/drift/app_database/generated/schema_v7.dart' as v7;

const tables = [
  'queue_entries',
  'queue_states',
  'search_history_entries',
  'setting_entries',
  'chart_snapshots',
  'chart_entries',
  'play_history_entries',
];

void main() {
  final out = Directory(Platform.environment['OUT']!);
  late Log log;
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    log = await Log.open(
      Directory('${out.path}/logs'),
      minimumLevel: LogLevel.debug,
    );
  });
  tearDownAll(() => log.close());

  Future<File> old(String name) async {
    final file = File('${out.path}/$name.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = v7.DatabaseAtV7(NativeDatabase(file));
    const track =
        "'bilibili', 'BV1fake' || n, '假的歌 ' || n, '作者', 1000 * n, "
        "'https://img.example.com/' || n || '.jpg', NULL, 7 * n, NULL, NULL";
    const cols =
        'plugin_id, track_id, title, author, duration_ms, cover_url, '
        'cover_large_url, play_count, part_count, url';
    String upTo(int n) =>
        'WITH RECURSIVE c(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM c '
        'WHERE n < $n)';
    for (final sql in [
      '${upTo(40)} INSERT INTO queue_entries (entry_id, play_order, $cols) '
          'SELECT n, n - 1, $track FROM c',
      'INSERT INTO queue_states (id, current_entry_id, next_entry_id, '
          "shuffled, repeat, position_ms) VALUES (0, 8, 41, 0, 'all', 83000)",
      '${upTo(12)} INSERT INTO search_history_entries (query, searched_at) '
          "SELECT '搜尋 ' || n, n FROM c",
      "INSERT INTO setting_entries (key, value) VALUES ('playback.volume', '0.42')",
      "INSERT INTO chart_snapshots (plugin_id, fetched_at) VALUES ('bilibili', 5)",
      '${upTo(20)} INSERT INTO chart_entries (rank, $cols) '
          'SELECT n - 1, $track FROM c',
      '${upTo(10000)} INSERT INTO play_history_entries ($cols, played_at) '
          'SELECT $track, n FROM c',
    ]) {
      await db.customStatement(sql);
    }
    await db.close();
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
    final file = await old('upgraded');
    final before7 = v7.DatabaseAtV7(NativeDatabase(file));
    final before = await dump(before7);
    await before7.close();
    final watch = Stopwatch()..start();
    final storage = await openStorage(file, log);
    print('opened and upgraded in ${watch.elapsedMilliseconds} ms');
    final db = storage.database!;
    expect(storage.notice, isNull);
    expect(await db.storedSchemaVersion(), 8);
    expect(await dump(db), before);
    for (final table in tables) {
      print('$table: ${before[table]!.length} rows, every column equal');
    }
    expect(storage.saved!.queue.entries, hasLength(40));
    expect(storage.recent, hasLength(8));
    await db.close();
  });

  test('failing part way changes nothing', () async {
    final file = await old('half');
    // 占住最後一張表的名字，前三張建好之後才失敗。
    final blocked = v7.DatabaseAtV7(NativeDatabase(file));
    await blocked.customStatement(
      'CREATE INDEX cached_playlist_tracks ON setting_entries (value)',
    );
    final before = await dump(blocked);
    await blocked.close();
    await (await openStorage(file, log)).database?.close();
    final after = v7.DatabaseAtV7(NativeDatabase(file));
    expect(await dump(after), before);
    final made = await after
        .customSelect(
          "SELECT name FROM sqlite_master WHERE name = 'cached_playlists'",
        )
        .get();
    expect(made, isEmpty);
    await after.customStatement('DROP INDEX cached_playlist_tracks');
    await after.close();
    final retried = (await openStorage(file, log)).database!;
    expect(await retried.storedSchemaVersion(), 8);
    expect(await dump(retried), before);
    await retried.close();
    print('failed part way: nothing changed, the next try upgrades it');
  });

  test('without the cache tables the app still opens its data', () async {
    final file = await old('broken-cache');
    final db = (await openStorage(file, log)).database!;
    for (final table in ['recommendation_entries', 'cached_playlist_tracks']) {
      await db.customStatement('DROP TABLE $table');
    }
    await db.close();
    final again = await openStorage(file, log);
    expect(again.notice, isNull);
    expect(again.saved!.queue.entries, hasLength(40));
    await again.database!.close();
    print('cache tables gone: the queue and history still open');
  });
}
