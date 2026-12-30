import 'package:drift/drift.dart';
import 'package:fmp/data/track_columns.dart';

/// 播放紀錄，每次開始出聲一列（決定 0136）；同一首播幾次就有幾列。
@DataClassName('PlayHistoryRow')
@TableIndex(name: 'play_history_track', columns: {#pluginId, #trackId})
class PlayHistoryEntries extends Table with TrackColumns {
  /// 越大越新。新舊看它，不看 [playedAt]：系統時鐘會往回調。
  IntColumn get id => integer().autoIncrement()();

  /// 開始出聲的時間（unix 毫秒）。
  IntColumn get playedAt => integer()();
}
