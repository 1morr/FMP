import 'package:drift/drift.dart';
import 'package:fmp/data/track_columns.dart';

/// 使用者的歌單，一張一列。遠端歌單的快取不在這裡（`remote_playlist_tables.dart`）。
@DataClassName('PlaylistRow')
class Playlists extends Table {
  /// 不重用：刪掉的歌單的 id 不會指到後來建的。
  IntColumn get id => integer().autoIncrement()();

  TextColumn get name => text()();

  /// 在音樂庫與側欄的順序，小的在前（`sort_keys.dart`）。
  IntColumn get sortKey => integer()();

  /// 建立的時間（unix 毫秒）。
  IntColumn get createdAt => integer()();

  /// 最近一次建立或加歌的時間（unix 毫秒）；「加入歌單」照它排。
  IntColumn get usedAt => integer()();
}

/// [Playlists] 的曲目，一首一列。主鍵讓同一首在一張歌單裡只有一列，也用來查一首歌
/// 在哪些歌單。
@DataClassName('PlaylistTrackRow')
@TableIndex(name: 'playlist_tracks_order', columns: {#playlistId, #sortKey})
class PlaylistTracks extends Table with TrackColumns {
  IntColumn get playlistId =>
      integer().references(Playlists, #id, onDelete: KeyAction.cascade)();

  /// 在歌單裡的順序，小的在前（`sort_keys.dart`）。
  IntColumn get sortKey => integer()();

  /// 加進歌單的時間（unix 毫秒）。
  IntColumn get addedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {pluginId, trackId, playlistId};
}
