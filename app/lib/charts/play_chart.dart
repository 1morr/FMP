import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/queue_controller.dart';

final playChartProvider = Provider<PlayChart>(PlayChart.new);

/// 整份播一張榜或「今日熱門」：取代佇列，現在聽不到的（[Track.access]）跳過。還沒
/// 抓到的先抓。播不了時回傳原因；播了、或使用者改了主意是 null。
class PlayChart {
  PlayChart(this._ref);

  final Ref _ref;

  Future<AppError?> chart(
    ChartRef chart, {
    bool shuffle = false,
    void Function()? onStarted,
  }) {
    SourceChart? now() => _ref.read(chartsProvider).find(chart);
    return _play(
      chart,
      tracks: () => now()?.chart?.tracks ?? const [],
      load: () => _ref.read(chartsProvider.notifier).refresh(only: chart),
      error: () => now()?.error,
      shuffle: shuffle,
      onStarted: onStarted,
    );
  }

  Future<AppError?> today(TodayHot today, {bool shuffle = false}) {
    ChartsState now() => _ref.read(chartsProvider).only(today.source);
    return _play(
      today,
      tracks: () => now().todayHot,
      load: () => _ref.read(chartsProvider.notifier).refresh(),
      error: () => now().charts
          .where((c) => !c.notHere)
          .map((c) => c.error)
          .nonNulls
          .firstOrNull,
      shuffle: shuffle,
    );
  }

  Future<AppError?> _play(
    Object id, {
    required List<Track> Function() tracks,
    required Future<void> Function() load,
    required AppError? Function() error,
    required bool shuffle,
    void Function()? onStarted,
  }) async {
    final fill = _ref.read(queueProvider.notifier).playSource(id);
    if (tracks().isEmpty) {
      await load();
      if (!_ref.mounted || !fill.live) return null;
    }
    final playable = [
      for (final track in tracks())
        if (track.access == null) track,
    ];
    if (playable.isEmpty) {
      fill.finish();
      return error() ?? const Unavailable(UnavailableReason.other);
    }
    if (fill.start(playable, shuffle: shuffle)) onStarted?.call();
    fill.finish();
    return null;
  }
}
