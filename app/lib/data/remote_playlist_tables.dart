import 'package:drift/drift.dart';
import 'package:fmp/data/track_columns.dart';

/// 存一張遠端歌單外觀的欄位。
mixin RemotePlaylistColumns on Table {
  TextColumn get pluginId => text()();
  TextColumn get playlistId => text()();
  TextColumn get title => text()();
  TextColumn get author => text().nullable()();
  TextColumn get description => text().nullable()();
  TextColumn get coverUrl => text().nullable()();
  TextColumn get coverLargeUrl => text().nullable()();
  IntColumn get trackCount => integer().nullable()();
  IntColumn get playCount => integer().nullable()();
  TextColumn get url => text().nullable()();
}

/// 每個音源最後一批推薦歌單的抓取時間（ARCHITECTURE〈快取〉），一個插件一列。
@DataClassName('RecommendationSnapshotRow')
class RecommendationSnapshots extends Table {
  TextColumn get pluginId => text()();

  /// 抓到的時間（unix 毫秒）。
  IntColumn get fetchedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {pluginId};
}

/// 最後一批推薦歌單，一張一列。
@DataClassName('RecommendationEntryRow')
class RecommendationEntries extends Table with RemotePlaylistColumns {
  /// 音源給的順序，從 0 起。
  IntColumn get rank => integer()();

  @override
  Set<Column<Object>> get primaryKey => {pluginId, rank};
}

/// 最近打開、讀到不能再讀的遠端歌單。只是快取，隨時可以丟；使用者自己的歌單不在這裡。
@DataClassName('CachedPlaylistRow')
class CachedPlaylists extends Table with RemotePlaylistColumns {
  IntColumn get unavailableCount => integer()();

  /// 音源說還有，但讀到上限就停了：這份不是整張。
  BoolColumn get stoppedEarly => boolean()();

  /// [CachedPlaylistTracks] 裡有幾首；對不上就當成沒有這份快取。
  IntColumn get storedTracks => integer()();

  /// 讀完的時間（unix 毫秒）。
  IntColumn get fetchedAt => integer()();

  /// 最近打開的時間（unix 毫秒）；放不下時先丟最久沒打開的。
  IntColumn get openedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {pluginId, playlistId};
}

/// [CachedPlaylists] 的曲目，一首一列。
@DataClassName('CachedPlaylistTrackRow')
class CachedPlaylistTracks extends Table with TrackColumns {
  TextColumn get playlistId => text()();

  /// 讀到時的身分為什麼聽不到（`TrackAccess` 的名稱）；聽得到或不知道是 null。沒有記
  /// 是哪個身分：身分變了要重讀歌單。
  TextColumn get access => text().nullable()();

  /// 在歌單裡的位置，從 0 起。
  IntColumn get position => integer()();

  @override
  Set<Column<Object>> get primaryKey => {pluginId, playlistId, position};
}
