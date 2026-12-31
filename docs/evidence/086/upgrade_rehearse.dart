// 演練 schema 8 升 9：用第 8 版的表建一份假資料，升級後逐欄比對；升到一半失敗；
// 次數的表壞掉時 App 還開得起來。資料全是假的。跑法見 README.md。
import 'dart:io';

import 'package:drift/drift.dart' show GeneratedDatabase, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/chart_store.dart';

import '../../../app/test/drift/app_database/generated/schema_v8.dart' as v8;

const tables = [
  'queue_entries',
  'queue_states',
  'search_history_entries',
  'setting_entries',
  'play_history_entries',
  'recommendation_snapshots',
  'recommendation_entries',
  'cached_playlists',
  'cached_playlist_tracks',
];

/// 換了主鍵、整張重建的兩張表。
const rebuilt = ['chart_snapshots', 'chart_entries'];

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
    final db = v8.DatabaseAtV8(NativeDatabase(file));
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
      for (final plugin in ['bilibili', 'netease', 'youtube']) ...[
        "INSERT INTO chart_snapshots VALUES ('$plugin', 5)",
        "${upTo(20)} INSERT INTO chart_entries (rank, $cols) SELECT n - 1, "
            "'$plugin', 'id' || n, '假的歌 ' || n, '作者', 1000 * n, "
            "'https://img.example.com/' || n || '.jpg', NULL, 7 * n, 2, "
            "'https://example.com/' || n FROM c",
      ],
      "INSERT INTO recommendation_snapshots VALUES ('youtube', 5)",
      "INSERT INTO recommendation_entries (rank, plugin_id, playlist_id, title) "
          "VALUES (0, 'youtube', 'p', '假歌單')",
      'INSERT INTO cached_playlists (plugin_id, playlist_id, title, '
          'unavailable_count, stopped_early, stored_tracks, fetched_at, '
          "opened_at) VALUES ('bilibili', 'p', '假歌單', 0, 0, 5000, 5, 5)",
      '${upTo(5000)} INSERT INTO cached_playlist_tracks (playlist_id, '
          "position, access, $cols) SELECT 'p', n, 'membership', $track FROM c",
      '${upTo(10000)} INSERT INTO play_history_entries ($cols, played_at) '
          'SELECT $track, n FROM c',
    ]) {
      await db.customStatement(sql);
    }
    await db.close();
    return file;
  }

  Future<Map<String, List<Map<String, Object?>>>> dump(
    GeneratedDatabase db, [
    List<String> of = tables,
  ]) async => {
    for (final table in of)
      table: [
        for (final row in await db.customSelect('SELECT * FROM $table').get())
          {...row.data},
      ],
  };

  test('every old column is the same after the upgrade', () async {
    final file = await old('upgraded');
    final before8 = v8.DatabaseAtV8(NativeDatabase(file));
    final before = await dump(before8);
    final charts = await dump(before8, rebuilt);
    await before8.close();
    final watch = Stopwatch()..start();
    final storage = await openStorage(file, log);
    print('opened and upgraded in ${watch.elapsedMilliseconds} ms');
    final db = storage.database!;
    expect(storage.notice, isNull);
    expect(await db.storedSchemaVersion(), 9);
    expect(await dump(db), before);
    const chartOf = {
      'bilibili': 'music',
      'netease': 'hot',
      'youtube': 'videos',
    };
    Map<String, Object?> plus(Map<String, Object?> row, bool entry) => {
      ...row,
      'chart_id': chartOf[row['plugin_id']],
      if (entry) 'access': null,
    };
    final after = await dump(db, rebuilt);
    for (final table in rebuilt) {
      expect(
        after[table],
        unorderedEquals([
          for (final row in charts[table]!) plus(row, table == 'chart_entries'),
        ]),
      );
      print(
        '$table: ${charts[table]!.length} rows, every old column equal, '
        'chart_id filled in',
      );
    }
    expect((await ChartStore(db).load()).length, 3);
    for (final table in tables) {
      print('$table: ${before[table]!.length} rows, every column equal');
    }
    expect(storage.saved!.queue.entries, hasLength(40));
    expect(storage.recent, hasLength(60));
    await db.close();
  });

  test('failing part way changes nothing', () async {
    final file = await old('half');
    // 占住新表的名字，兩張榜的表重建好之後才失敗。
    final blocked = v8.DatabaseAtV8(NativeDatabase(file));
    await blocked.customStatement(
      'CREATE INDEX list_plays ON setting_entries (value)',
    );
    final before = await dump(blocked, [...tables, ...rebuilt]);
    await blocked.close();
    await (await openStorage(file, log)).database?.close();
    final after = v8.DatabaseAtV8(NativeDatabase(file));
    expect(await dump(after, [...tables, ...rebuilt]), before);
    final columns = await after
        .customSelect("SELECT name FROM pragma_table_info('chart_entries')")
        .get();
    expect([
      for (final c in columns) c.read<String>('name'),
    ], isNot(contains('chart_id')));
    await after.customStatement('DROP INDEX list_plays');
    await after.close();
    final retried = (await openStorage(file, log)).database!;
    expect(await retried.storedSchemaVersion(), 9);
    expect(await dump(retried), {for (final t in tables) t: before[t]});
    await retried.close();
    print('failed part way: nothing changed, the next try upgrades it');
  });

  test('without the new tables the app still opens its data', () async {
    final file = await old('broken');
    final db = (await openStorage(file, log)).database!;
    for (final table in ['chart_entries', 'list_plays']) {
      await db.customStatement('DROP TABLE $table');
    }
    await db.close();
    final again = await openStorage(file, log);
    expect(again.notice, isNull);
    expect(again.saved!.queue.entries, hasLength(40));
    await again.database!.close();
    print('chart and count tables gone: the queue and history still open');
  });
}
