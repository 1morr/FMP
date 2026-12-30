import 'package:fmp/domain/track.dart';

/// 遠端歌單（`GLOSSARY.md`）的身分：提供它的插件 id 加歌單 id。
class RemotePlaylistRef {
  const RemotePlaylistRef({required this.pluginId, required this.playlistId});

  final String pluginId;

  /// 格式由插件決定，宿主不解讀，只交回同一個插件。
  final String playlistId;

  /// log 用的 `<插件 id>/<歌單 id>`。
  String get logId => '$pluginId/$playlistId';

  @override
  bool operator ==(Object other) =>
      other is RemotePlaylistRef &&
      other.pluginId == pluginId &&
      other.playlistId == playlistId;

  @override
  int get hashCode => Object.hash(pluginId, playlistId);

  @override
  String toString() => logId;
}

/// 音源上的一張歌單的外觀，不含曲目；選填的欄位音源沒給時是 null。
class RemotePlaylist {
  const RemotePlaylist({
    required this.ref,
    required this.title,
    this.author,
    this.description,
    this.coverUrl,
    this.coverLargeUrl,
    this.trackCount,
    this.playCount,
    this.url,
  });

  final RemotePlaylistRef ref;
  final String title;

  /// 建立者。
  final String? author;
  final String? description;
  final String? coverUrl;
  final String? coverLargeUrl;

  /// 音源標示的首數，含下架、聽不到的。
  final int? trackCount;
  final int? playCount;
  final String? url;
}

/// 讀遠端歌單拿到的一頁。
class RemotePlaylistPage {
  const RemotePlaylistPage({
    required this.tracks,
    this.playlist,
    this.unavailableCount = 0,
    this.nextPageToken,
  });

  /// 第一頁才有。
  final RemotePlaylist? playlist;

  /// 照歌單的順序，同一首可以重複。
  final List<Track> tracks;

  /// 這一頁少了幾首（下架、隱藏、讀不懂）。
  final int unavailableCount;

  /// 下一頁的權杖，讀完了是 null。不寫 log。
  final String? nextPageToken;
}

/// 音源推薦的一批歌單，和抓到它的時間。
class RecommendedPlaylists {
  const RecommendedPlaylists({
    required this.playlists,
    required this.fetchedAt,
  });

  final List<RemotePlaylist> playlists;
  final DateTime fetchedAt;
}

/// 讀到不能再讀的一張歌單，和讀完它的時間。
class RemotePlaylistContents {
  const RemotePlaylistContents({
    required this.playlist,
    required this.tracks,
    required this.unavailableCount,
    required this.fetchedAt,
    this.stoppedEarly = false,
  });

  final RemotePlaylist playlist;
  final List<Track> tracks;
  final int unavailableCount;
  final DateTime fetchedAt;

  /// 音源說還有，但到了上限就停：不是整張。
  final bool stoppedEarly;
}
