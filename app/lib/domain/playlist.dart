import 'package:fmp/domain/track.dart';

/// 使用者在 App 裡的一張歌單的身分。
class LocalPlaylistRef {
  const LocalPlaylistRef(this.id);

  final int id;

  @override
  bool operator ==(Object other) => other is LocalPlaylistRef && other.id == id;

  @override
  int get hashCode => Object.hash(LocalPlaylistRef, id);

  @override
  String toString() => 'local/$id';
}

/// 一張歌單的外觀，不含曲目。
class LocalPlaylist {
  const LocalPlaylist({
    required this.ref,
    required this.name,
    required this.trackCount,
    required this.createdAt,
    required this.usedAt,
    this.coverUrl,
    this.coverLargeUrl,
    this.sources = const {},
  });

  final LocalPlaylistRef ref;
  final String name;
  final int trackCount;

  final DateTime createdAt;

  /// 最近一次建立或加歌。
  final DateTime usedAt;

  /// 第一首的封面；沒有歌、或那首沒有封面時是 null。
  final String? coverUrl;
  final String? coverLargeUrl;

  /// 裡面的歌來自哪些音源（插件 id）。
  final Set<String> sources;
}

/// 把幾首歌加進歌單的結果。
class AddedTracks {
  const AddedTracks({required this.added, required this.alreadyThere});

  /// 真的加進去的；復原就是移除它們。
  final List<TrackRef> added;

  /// 本來就在裡面、沒有再加的有幾首。
  final int alreadyThere;
}
