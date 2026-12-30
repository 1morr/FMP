import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:go_router/go_router.dart';

/// 推薦歌單的「看全部」。
const recommendedPath = '/recommended';

/// 音源上的一張歌單。
const remotePlaylistPath = '/playlist/:source/:id';

void openRecommended(BuildContext context) =>
    unawaited(context.push(recommendedPath));

void openRemotePlaylist(BuildContext context, RemotePlaylistRef playlist) =>
    unawaited(
      context.push(
        '/playlist/${Uri.encodeComponent(playlist.pluginId)}'
        '/${Uri.encodeComponent(playlist.playlistId)}',
      ),
    );

/// 歌單的封面在卡片與標頭之間移動時認的標籤。
@immutable
class PlaylistCoverTag {
  const PlaylistCoverTag(this.playlist);

  final Object playlist;

  @override
  bool operator ==(Object other) =>
      other is PlaylistCoverTag && other.playlist == playlist;

  @override
  int get hashCode => Object.hash(PlaylistCoverTag, playlist);
}
