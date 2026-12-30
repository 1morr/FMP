import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';

/// 目前這首在畫面上的樣子：使用者要它播、還沒出聲（[loading]），真的在響，
/// 或停著（暫停、播完、播不了）。
enum NowState { loading, playing, paused }

NowState nowStateOf(PlaybackStatus status) => switch (status) {
  PlaybackStatus.resolving ||
  PlaybackStatus.loading ||
  PlaybackStatus.waitingForNetwork ||
  PlaybackStatus.buffering => NowState.loading,
  PlaybackStatus.playing => NowState.playing,
  PlaybackStatus.paused ||
  PlaybackStatus.completed ||
  PlaybackStatus.failed => NowState.paused,
};

/// 正在播的是 `id` 這一份（歌單、榜）時它的狀態，不是就 null；要播它、還沒讀到歌
/// 也算載入中。
final sourceStateProvider = Provider.family<NowState?, Object>((ref, id) {
  if (ref.watch(startingSourceProvider) == id) return NowState.loading;
  if (ref.watch(playingSourceProvider) != id) return null;
  final status = ref.watch(playbackProvider.select((s) => s?.status));
  return status == null ? null : nowStateOf(status);
});

/// [track] 是目前這首時它的狀態，不是就 null。
ProviderListenable<NowState?> nowStateFor(TrackRef track) =>
    playbackProvider.select(
      (state) => state?.track.ref == track ? nowStateOf(state!.status) : null,
    );
