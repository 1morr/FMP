// 升級演練（票 064）：造一份像真的 schema 9 資料庫檔，照 App 的 openStorage 打開
// （先備份、再升到 10），逐列比對舊的 12 張表；再弄壞它，看升級前的備份還原得回來。
// 不碰任何 App 的資料夾，檔案都在暫存目錄。
//
// 重跑：複製成 app/test/upgrade_rehearse_test.dart，在 app/ 跑
// `flutter test test/upgrade_rehearse_test.dart`，跑完刪掉。
import 'dart:io';

import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/app/storage_notice.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database_backup.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:sqlite3/sqlite3.dart';

import 'drift/app_database/generated/schema.dart';

const _rows = {
  'queue_entries': 1200,
  'queue_states': 1,
  'search_history_entries': 9,
  'chart_snapshots': 7,
  'chart_entries': 700,
  'setting_entries': 20,
  'play_history_entries': 10000,
  'recommendation_snapshots': 2,
  'recommendation_entries': 40,
  'cached_playlists': 20,
  'cached_playlist_tracks': 6000,
  'list_plays': 30,
};

Map<String, List<List<Object?>>> _read(File file) {
  final database = sqlite3.open(file.path);
  try {
    return {
      for (final table in _rows.keys)
        table: [
          for (final row in database.select('SELECT * FROM $table')) row.values,
        ],
    };
  } finally {
    database.close();
  }
}

void main() {
  test('schema 9 to 10 on a made-up database', () async {
    final dir = Directory.systemTemp.createTempSync('fmp_rehearse_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/fmp.sqlite');
    final old = await SchemaVerifier(GeneratedHelper()).schemaAt(9);
    final raw = old.rawDatabase;
    for (final MapEntry(key: table, value: rows) in _rows.entries) {
      final columns = raw.select("SELECT * FROM pragma_table_info('$table')");
      final values = [
        for (final c in columns)
          switch ((c['name'], c['type'])) {
            ('shuffled', _) => '0',
            ('stopped_early', _) => 'n % 2',
            ('repeat', _) => "'off'",
            ('current_entry_id', _) => '5',
            ('next_entry_id', _) => '1200',
            (_, 'INTEGER') => 'n',
            (final name, _) => "'$name 內容 ' || n",
          },
      ];
      raw.execute(
        'WITH RECURSIVE c(n) AS (SELECT 0 UNION ALL '
        'SELECT n + 1 FROM c WHERE n < ${rows - 1}) '
        'INSERT INTO $table SELECT ${values.join(', ')} FROM c',
      );
    }
    raw.execute('VACUUM INTO ?', [file.path]);
    old.close();
    final before = _read(file);
    for (final MapEntry(key: table, value: rows) in before.entries) {
      expect(rows, hasLength(_rows[table]!), reason: table);
    }
    final beforeCheck = await checkDatabaseFile(file);

    final log = await Log.open(Directory('${dir.path}/logs'),
        minimumLevel: LogLevel.debug);
    final watch = Stopwatch()..start();
    final storage = await openStorage(file, log);
    watch.stop();
    expect(storage.notice, isNull);
    expect(storage.saved!.queue.entries.length, 1200);
    expect(storage.settings, hasLength(20));
    expect(storage.recent, isNotEmpty);
    await storage.database!.close();
    expect(_read(file), before);

    final backup = DatabaseBackups(databaseBackupDirectory(file)).list().single;
    final backupCheck = await checkDatabaseFile(backup.file);
    print('before: version ${beforeCheck.version}, ${file.lengthSync()} bytes');
    print('opened in ${watch.elapsedMilliseconds} ms, every row of '
        '${_rows.length} tables unchanged, '
        'version ${(await checkDatabaseFile(file)).version}');
    print('backup before the upgrade: version ${backupCheck.version}, '
        '${backup.file.lengthSync()} bytes');

    // 弄壞升級好的檔。
    final handle = file.openSync(mode: FileMode.append)
      ..setPositionSync(40960)
      ..writeFromSync(List.filled(40960, 0xAB))
      ..closeSync();
    expect(handle.path, file.path);
    final restored = await openStorage(file, log);
    expect(restored.notice, isA<DatabaseRestored>());
    expect(restored.saved!.queue.entries.length, 1200);
    await restored.database!.close();
    final after = _read(file);
    const caches = {
      'chart_snapshots',
      'chart_entries',
      'recommendation_snapshots',
      'recommendation_entries',
      'cached_playlists',
      'cached_playlist_tracks',
    };
    for (final table in _rows.keys) {
      expect(after[table], caches.contains(table) ? isEmpty : before[table],
          reason: table);
    }
    await log.close();
    print('damaged and restored: queue, settings and history as before, '
        'caches empty, version ${(await checkDatabaseFile(file)).version}');
    print(File('${dir.path}/logs/${Log.fileName}').readAsStringSync());
  });
}
