import 'package:drift/drift.dart';
import 'package:fmp/data/track_columns.dart';

/// 每張榜最後一份的抓取時間（ARCHITECTURE〈快取〉），一張榜一列。
@DataClassName('ChartSnapshotRow')
class ChartSnapshots extends Table {
  TextColumn get pluginId => text()();

  /// 插件宣告的榜 id。
  TextColumn get chartId => text()();

  /// 抓到這份榜的時間（unix 毫秒）。
  IntColumn get fetchedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {pluginId, chartId};
}

/// 每張榜最後一份的每一名，一名一列。
@DataClassName('ChartEntryRow')
class ChartEntries extends Table with TrackColumns {
  TextColumn get chartId => text()();

  /// 抓到時為什麼聽不到（`TrackAccess` 的名稱），聽得到是 `playable`；null 是
  /// schema 9 之前存的，那時沒有記。
  TextColumn get access => text().nullable()();

  /// 名次，從 0 起（第 1 名是 0）。
  IntColumn get rank => integer()();

  @override
  Set<Column<Object>> get primaryKey => {pluginId, chartId, rank};
}
