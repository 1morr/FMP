import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/home/chart_play.dart' show sourceNameOf;
import 'package:fmp/ui/playlist/play_playlist.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';

/// 別的音源（不算 `pluginId`）有沒有連得到的：讀不到歌單時，分清是只有這個音源連不
/// 上，還是整個沒有網路。只在寫著連不上的時候看一次，重試後再看。
final otherSourcesUpProvider = FutureProvider.autoDispose.family<bool, String>((
  ref,
  pluginId,
) async {
  final host = await ref.read(pluginHostProvider.future);
  for (final plugin in host.plugins) {
    if (plugin.manifest.id == pluginId) continue;
    if (plugin.manifest.apiHost case final api?) {
      if (!ref.mounted) return false;
      if (await ref.read(networkCheckProvider).reaches(api)) return true;
    }
  }
  return false;
});

/// 音源上的一張公開歌單。打開只讀第一頁，快捲到底再讀；找歌與排序才一路讀完。
/// 從推薦歌單點進來時，名稱與封面先用推薦給的，封面之後也不換（決定 0172）。
class RemotePlaylistDetailPage extends ConsumerStatefulWidget {
  const RemotePlaylistDetailPage({
    super.key,
    required this.playlist,
    this.from,
  });

  final RemotePlaylistRef playlist;
  final OpenedFrom? from;

  @override
  ConsumerState<RemotePlaylistDetailPage> createState() =>
      _RemotePlaylistDetailPageState();
}

class _RemotePlaylistDetailPageState
    extends ConsumerState<RemotePlaylistDetailPage> {
  /// 推薦裡的那一張，或首頁捷徑記著的；打開之後推薦換了一批也不變。
  late final RemotePlaylist? _recommended =
      ref.read(recommendationsProvider).find(widget.playlist) ??
      widget.from?.playlist;
  bool _readingAll = false;

  RemotePlaylistReader get _reader =>
      ref.read(remotePlaylistProvider(widget.playlist).notifier);

  Future<void> _readAll() async {
    if (_readingAll) return;
    _readingAll = true;
    await _reader.readWhile(() => mounted);
    _readingAll = false;
  }

  void _retry() {
    final state = ref.read(remotePlaylistProvider(widget.playlist));
    unawaited(state.atEnd ? _reader.refresh() : _reader.readMore(byUser: true));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final provider = remotePlaylistProvider(widget.playlist);
    final state = ref.watch(provider);
    ref.listen(provider, (_, now) {
      // 讀到一半的下一頁不算：前面的才剛讀到，歌單還在。
      if (now.error is NotFound && (now.tracks.isEmpty || now.atEnd)) {
        ref.read(listPlaysProvider.notifier).forget(widget.playlist);
      }
    });
    final read = state.playlist;
    final recommended = _recommended;
    final cover = recommended?.coverUrl == null ? read : recommended;
    final error = state.error;
    final manifest = ref.watch(
      pluginManifestProvider(widget.playlist.pluginId),
    );
    final source = manifest?.name ?? '';
    final onlyThisSource =
        error is NetworkError &&
        (ref.watch(otherSourcesUpProvider(widget.playlist.pluginId)).value ??
            false);
    final playlist =
        read ?? recommended ?? RemotePlaylist(ref: widget.playlist, title: '');
    return PlaylistView(
      id: widget.playlist,
      sortKey: widget.playlist.logId,
      heroTag: widget.from?.coverTag ?? PlaylistCoverTag(widget.playlist),
      title: playlist.title,
      coverUrl: cover?.coverLargeUrl ?? cover?.coverUrl,
      coverPreviewUrl: cover?.coverUrl,
      pluginId: widget.playlist.pluginId,
      count:
          playlistCountText(t, state) ??
          switch (recommended?.trackCount) {
            final count? when !state.atEnd => t.playlist.count(n: count),
            _ => null,
          },
      tracks: state.tracks,
      loading: state.loading,
      complete: state.atEnd,
      playable: !nothingPlayable(state),
      problem: error == null
          ? null
          : (
              text: onlyThisSource && manifest != null
                  ? t.home.unreachable(sources: sourceNameOf(manifest))
                  : _problem(t, state, error, source),
              onRetry: _retry,
            ),
      note: state.stoppedEarly
          ? t.playlist.capped(count: state.tracks.length)
          : null,
      onPlay: () => playOrPausePlaylist(ref, playlist),
      onShuffle: () => playPlaylist(ref, playlist, shuffle: true),
      onNeedMore: () => unawaited(_reader.readMore()),
      onNeedAll: () => unawaited(_readAll()),
    );
  }

  static String _problem(
    Translations t,
    RemotePlaylistState state,
    AppError error,
    String source,
  ) => switch (error) {
    NetworkError() => t.playlist.offline,
    RateLimited() => t.search.error.rateLimited(source: source),
    NotFound() when state.tracks.isEmpty => t.playlist.gone,
    _ when state.tracks.isEmpty => t.playlist.failed,
    _ => t.playlist.moreFailed,
  };
}
