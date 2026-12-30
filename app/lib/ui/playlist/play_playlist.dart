import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/toast/toast.dart';

/// 播 [playlist] 整張；正在播的就是它時是暫停或繼續。讀不到或只讀到一部分時提示。
void playOrPausePlaylist(WidgetRef ref, RemotePlaylist playlist) {
  // 還在讀第一頁時再按一次不重來。
  if (ref.read(startingSourceProvider) == playlist.ref) return;
  if (ref.read(playingSourceProvider) == playlist.ref) {
    unawaited(ref.read(playbackProvider.notifier).playPause());
    return;
  }
  playPlaylist(ref, playlist);
}

void playPlaylist(
  WidgetRef ref,
  RemotePlaylist playlist, {
  bool shuffle = false,
}) {
  // 畫面可能在讀的途中關掉，先拿好要用的東西。
  final play = ref.read(playRemotePlaylistProvider);
  final toasts = ref.read(toastProvider.notifier);
  final source =
      ref.read(pluginManifestProvider(playlist.ref.pluginId))?.name ?? '';
  unawaited(
    play(playlist.ref, shuffle: shuffle).then((failure) {
      if (failure == null) return;
      final reason = playlistErrorReason(t, failure.error, source);
      toasts.show(
        ToastMessage(
          failure.queued == 0
              ? t.playlist.notPlayed(title: playlist.title, reason: reason)
              : t.playlist.partlyQueued(count: failure.queued, reason: reason),
          icon: FmpIcons.warn,
        ),
      );
    }),
  );
}

/// 讀不到歌單的原因，一句話；[source] 是音源名稱。
String playlistErrorReason(Translations t, AppError error, String source) =>
    switch (error) {
      NetworkError() => t.search.error.network,
      RateLimited() => t.search.error.rateLimited(source: source),
      _ => '',
    };

/// 歌單有幾首：讀完了才知道幾首聽不到；數不出少了哪些時只寫讀到幾首。還不知道是
/// null。
String? playlistCountText(Translations t, RemotePlaylistState state) {
  final stated = state.playlist?.trackCount;
  if (!state.atEnd) return stated == null ? null : t.playlist.count(n: stated);
  if (state.isIncomplete) return t.playlist.count(n: state.tracks.length);
  final missing = state.unavailableCount;
  final total = stated ?? state.tracks.length + missing;
  return missing == 0
      ? t.playlist.count(n: total)
      : t.playlist.countMissing(total: total, missing: missing);
}
