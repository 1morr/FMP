import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/chart_tables.dart';
import 'package:fmp/data/database.steps.dart';
import 'package:fmp/data/list_play_tables.dart';
import 'package:fmp/data/play_history_tables.dart';
import 'package:fmp/data/playlist_tables.dart';
import 'package:fmp/data/queue_tables.dart';
import 'package:fmp/data/remote_playlist_tables.dart';
import 'package:fmp/data/search_history_tables.dart';
import 'package:fmp/data/settings_tables.dart';
import 'package:fmp/domain/queue.dart';

part 'database.g.dart';

/// 整個 App 共用的資料庫。`main` 啟動時開好再 override 進來；沒有資料庫
/// （開不了，或測試沒給）時是 null，什麼都不保存。
final appDatabaseProvider = Provider<AppDatabase?>((ref) => null);

/// SQLite 說資料庫檔本身壞了：結果碼 SQLITE_CORRUPT（11）或 SQLITE_NOTADB
/// （26）。權限、磁碟滿這類其他開檔錯誤不算。
bool isCorruptDatabase(Object error) {
  final cause = error is DriftRemoteException ? error.remoteCause : error;
  return cause is SqliteException && const {11, 26}.contains(cause.resultCode);
}

/// 能寫進 log 的資料庫錯誤：型別與 SQLite 或系統的錯誤碼。例外本身的內文帶著整句
/// SQL 與參數（曲名、網址），或完整的路徑（有使用者名稱）。
String describeDatabaseError(Object error) {
  final cause = error is DriftRemoteException ? error.remoteCause : error;
  return switch (cause) {
    SqliteException() =>
      'SqliteException, SQLite code ${cause.extendedResultCode}',
    FileSystemException() =>
      '${cause.runtimeType}, OS error ${cause.osError?.errorCode}',
    _ => '${cause.runtimeType}',
  };
}

/// 新版的 drift 資料庫。檔案位置由 `platform/` 決定（architecture〈依賴規則〉），這裡只管
/// schema 與升級。
///
/// 改 schema 的流程（快照、[migration]、升級測試）照 architecture〈測試策略〉。
@DriftDatabase(
  tables: [
    QueueEntries,
    QueueStates,
    SearchHistoryEntries,
    ChartSnapshots,
    ChartEntries,
    SettingEntries,
    PlayHistoryEntries,
    RecommendationSnapshots,
    RecommendationEntries,
    CachedPlaylists,
    CachedPlaylistTracks,
    ListPlays,
    Playlists,
    PlaylistTracks,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// 開在 [file] 上；SQLite 跑在背景 isolate，不卡 UI。
  AppDatabase.open(File file) : this(NativeDatabase.createInBackground(file));

  /// 只在記憶體裡，關掉就沒有了。
  AppDatabase.inMemory() : this(NativeDatabase.memory());

  /// 把整個資料庫複製成 [file]（SQLite 的 `VACUUM INTO`：開著也能做出一致
  /// 的副本）。[file] 已存在時丟例外，不覆寫。
  Future<void> copyTo(File file) =>
      customStatement('VACUUM INTO ?', [file.path]);

  /// 這個 App 認得的 schema 版本；開檔之前就要知道（`database_backup.dart`）。
  static const version = 10;

  @override
  int get schemaVersion => version;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    // 整段升級連同版本號是一個交易：drift 自己不包，做到一半失敗的話，留下的
    // 欄位會讓之後每次升級都撞到「欄位已存在」。
    onUpgrade: (m, from, to) => transaction(() => _upgrade(m, from, to)),
    // 外鍵預設是關的，而且每條連線要各自打開。
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );

  static final OnUpgrade _upgrade = stepByStep(
    from1To2: (m, schema) async {
      await m.createTable(schema.queueEntries);
      await m.createTable(schema.queueStates);
    },
    from2To3: (m, schema) async {
      await m.createTable(schema.searchHistoryEntries);
    },
    from3To4: (m, schema) async {
      await m.addColumn(schema.queueEntries, schema.queueEntries.coverLargeUrl);
    },
    from4To5: (m, schema) async {
      await m.createTable(schema.chartSnapshots);
      await m.createTable(schema.chartEntries);
    },
    from5To6: (m, schema) async {
      await m.createTable(schema.settingEntries);
    },
    from6To7: (m, schema) async {
      final queue = schema.queueEntries;
      await m.addColumn(queue, queue.playCount);
      await m.addColumn(queue, queue.partCount);
      await m.addColumn(queue, queue.url);
      await m.createTable(schema.playHistoryEntries);
      await m.createIndex(schema.playHistoryTrack);
    },
    from7To8: (m, schema) async {
      await m.createTable(schema.recommendationSnapshots);
      await m.createTable(schema.recommendationEntries);
      await m.createTable(schema.cachedPlaylists);
      await m.createTable(schema.cachedPlaylistTracks);
    },
    from8To9: (m, schema) async {
      // 以前一個音源只有一張榜，都是現在的第一張。
      const chartId = CustomExpression<String>(
        "CASE plugin_id WHEN 'bilibili' THEN 'music' "
        "WHEN 'netease' THEN 'hot' WHEN 'youtube' THEN 'videos' "
        "ELSE '' END",
      );
      final snapshots = schema.chartSnapshots;
      final entries = schema.chartEntries;
      await m.alterTable(
        TableMigration(
          snapshots,
          columnTransformer: {snapshots.chartId: chartId},
        ),
      );
      await m.alterTable(
        TableMigration(
          entries,
          columnTransformer: {entries.chartId: chartId},
          newColumns: [entries.access],
        ),
      );
      await m.createTable(schema.listPlays);
    },
    from9To10: (m, schema) async {
      await m.createTable(schema.playlists);
      await m.createTable(schema.playlistTracks);
      await m.createIndex(schema.playlistTracksOrder);
    },
  );

  /// 檔案裡記的 schema 版本（`PRAGMA user_version`）。查詢會讓資料庫真的
  /// 開起來並跑完建立或升級，啟動時用它確認開庫成功。
  Future<int> storedSchemaVersion() async {
    final row = await customSelect('PRAGMA user_version').getSingle();
    return row.read<int>('user_version');
  }
}
