import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/toast/toast.dart';

/// 正在播的就是 [source] 這一份時暫停或繼續，不是就 [play]。
void playOrPauseSource(WidgetRef ref, Object source, void Function() play) {
  // 還在讀第一頁時再按一次不重來。
  if (ref.read(startingSourceProvider) == source) return;
  if (ref.read(playingSourceProvider) == source) {
    unawaited(ref.read(playbackProvider.notifier).playPause());
    return;
  }
  play();
}

/// 播 [playlist] 整張；正在播的就是它時是暫停或繼續。讀不到或只讀到一部分時提示。
void playOrPausePlaylist(WidgetRef ref, RemotePlaylist playlist) =>
    playOrPauseSource(ref, playlist.ref, () => playPlaylist(ref, playlist));

void playPlaylist(
  WidgetRef ref,
  RemotePlaylist playlist, {
  bool shuffle = false,
}) {
  // 畫面可能在讀的途中關掉，先拿好要用的東西。
  final play = ref.read(playRemotePlaylistProvider);
  final toasts = ref.read(toastProvider.notifier);
  final plays = ref.read(listPlaysProvider.notifier);
  final source =
      ref.read(pluginManifestProvider(playlist.ref.pluginId))?.name ?? '';
  unawaited(
    play(
      playlist.ref,
      shuffle: shuffle,
      onStarted: () => plays.record(
        playlist.ref,
        title: playlist.title,
        coverUrl: playlist.coverUrl,
        coverLargeUrl: playlist.coverLargeUrl,
      ),
    ).then((failure) {
      if (failure == null) return;
      if (failure case (error: NotFound(), queued: 0)) {
        plays.forget(playlist.ref);
      }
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

/// 播不了歌單的原因，一句話；[error] 是 null 時是沒有歌，[source] 是音源名稱。
String playlistErrorReason(Translations t, AppError? error, String source) =>
    switch (error) {
      null => t.playlist.empty,
      NetworkError() => t.search.error.network,
      RateLimited() => t.search.error.rateLimited(source: source),
      Unavailable(reason: UnavailableReason.membershipRequired) =>
        t.playlist.nothingPlayable,
      Unavailable() => t.playlist.nothingOffered(source: source),
      _ => '',
    };

/// 歌單有幾首，要會員、要買、無法播放的各幾首；三種都有時合成一個數字，每一列自己寫原因。
/// 整張都無法播放時改寫為什麼。讀完了才知道後面這些；數不出少了哪些時只寫讀到幾首。還不
/// 知道是 null。
String? playlistCountText(Translations t, RemotePlaylistState state) {
  final p = t.playlist;
  final stated = state.playlist?.trackCount;
  if (!state.atEnd) return stated == null ? null : p.count(n: stated);
  final missing = state.isIncomplete ? 0 : state.unavailableCount;
  final total = state.isIncomplete
      ? state.tracks.length
      : stated ?? state.tracks.length + missing;
  int locked(TrackAccess access) =>
      state.tracks.where((t) => t.access == access).length;
  final membership = locked(TrackAccess.membership);
  final purchase = locked(TrackAccess.purchase);
  final unavailable = locked(TrackAccess.unavailable);
  final silent = unavailable + missing;
  return [
    p.count(n: total),
    if (nothingPlayable(state))
      if (unavailable == 0)
        p.allLocked
      else if (membership * 2 > state.tracks.length)
        p.mostlyMembership
      else
        p.allUnavailable
    else if (membership > 0 && purchase > 0 && silent > 0)
      p.cannotPlay(n: membership + purchase + silent)
    else ...[
      if (membership > 0) p.membership(n: membership),
      if (purchase > 0) p.purchase(n: purchase),
      if (silent > 0) p.missing(n: silent),
    ],
  ].join(p.countJoin);
}

/// 整張讀完了，現在每一首都無法播放。
bool nothingPlayable(RemotePlaylistState state) =>
    state.atEnd &&
    state.tracks.isNotEmpty &&
    state.tracks.every((t) => t.access != null);
