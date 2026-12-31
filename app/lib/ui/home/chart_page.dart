import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/home_source.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/charts/charts_upkeep.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/home/chart_play.dart';
import 'package:fmp/ui/home/chart_shelf.dart';
import 'package:fmp/ui/home/home_source.dart';
import 'package:fmp/ui/playlist/play_playlist.dart';
import 'package:fmp/ui/playlist/playlist_header.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';

/// 整張榜（決定 0170）：和歌單同一頁，多了名次、換一張榜與重新整理，沒有找歌與
/// 排序。
class ChartPage extends ConsumerStatefulWidget {
  const ChartPage({super.key, required this.chart, this.from});

  final ChartRef chart;
  final OpenedFrom? from;

  @override
  ConsumerState<ChartPage> createState() => _ChartPageState();
}

class _ChartPageState extends ConsumerState<ChartPage> {
  /// 現在看的那張；在這一頁上換榜不疊新的一頁。
  late ChartRef _chart = widget.chart;

  void _refresh() =>
      unawaited(ref.read(chartsProvider.notifier).refresh(only: _chart));

  @override
  Widget build(BuildContext context) {
    keepChartsFresh(context, ref);
    final t = context.t;
    final table = FormFactor.of(context).density == Density.pointer;
    final all = ref.watch(chartsProvider);
    final choices = all
        .only(shownSourceOf(all, ref.watch(homeSourceProvider)))
        .charts;
    final source = all.find(_chart);
    final chart = source?.chart;
    final tracks = chart?.tracks ?? const <Track>[];
    final cover = source == null ? null : chartCoverOf(source);
    final contents = RemotePlaylistState(
      tracks: tracks,
      atEnd: tracks.isNotEmpty,
    );
    final notHere = source?.notHere ?? false;
    // 不提供的榜在背景再問時，畫面照樣是那句話。
    final loading = !notHere && (source?.loading ?? all.starting);
    final error = source?.error;
    return PlaylistView(
      id: _chart,
      sortKey: '',
      heroTag: _chart == widget.chart && widget.from?.coverTag != null
          ? widget.from!.coverTag!
          : PlaylistCoverTag(_chart),
      title: source == null ? '' : fullChartTitleOf(context, source),
      description: source == null ? null : chartDescriptionOf(context, source),
      coverUrl: cover?.coverLargeUrl ?? cover?.coverUrl,
      coverPreviewUrl: cover?.coverUrl,
      pluginId: _chart.pluginId,
      count: playlistCountText(t, contents),
      tracks: tracks,
      loading: loading,
      playable: source != null && !nothingPlayable(contents),
      ranked: true,
      listTools: false,
      problem: notHere
          ? (
              text: notHereText(t, ChartsState(charts: [source!]))!,
              onRetry: null,
            )
          : error == null
          ? source == null && !loading
                ? (text: t.home.error.failed, onRetry: _refresh)
                : null
          : (
              text: chartErrorReason(
                t,
                error,
                all.only(_chart.pluginId),
                source: source!.manifest.name,
              ),
              onRetry: _refresh,
            ),
      onPlay: () => playOrPauseChart(context, ref, source!),
      onShuffle: () => playChart(context, ref, source!, shuffle: true),
      actions: [
        PlaylistRoundButton(
          icon: FmpIcons.refresh,
          loading: loading,
          tooltip: chart == null
              ? t.search.error.retry
              : t.home.refresh(
                  age: chartAgeText(
                    t,
                    ref
                        .watch(chartsClockProvider)()
                        .difference(chart.fetchedAt),
                  ),
                ),
          onTap: (_) => _refresh(),
        ),
      ],
      filters: [
        if (choices.length > 1)
          for (final choice in choices)
            FilterChipButton.roomy(
              label: chartTitleOf(context, choice),
              pluginId: choice.manifest.id,
              on: choice.ref == _chart,
              table: table,
              onTap: () => setState(() => _chart = choice.ref),
            ),
      ],
    );
  }
}

/// 「今日熱門」：各音源的榜混成的一份（[ChartsState.todayHot]）。
class TodayHotPage extends ConsumerStatefulWidget {
  const TodayHotPage({super.key});

  @override
  ConsumerState<TodayHotPage> createState() => _TodayHotPageState();
}

class _TodayHotPageState extends ConsumerState<TodayHotPage> {
  List<Track> _tracks = const [];
  List<Chart?>? _mixedFrom;

  /// 榜沒有換新的就還是同一份，選取與排好的順序不用重來。
  List<Track> _mix(ChartsState charts) {
    final from = [for (final c in charts.charts) c.chart];
    if (!listEquals(from, _mixedFrom)) {
      _mixedFrom = from;
      _tracks = charts.todayHot;
    }
    return _tracks;
  }

  @override
  Widget build(BuildContext context) {
    keepChartsFresh(context, ref);
    final t = context.t;
    final all = ref.watch(chartsProvider);
    final today = TodayHot(shownSourceOf(all, ref.watch(homeSourceProvider)));
    final charts = all.only(today.source);
    final tracks = _mix(charts);
    final cover = todayCoverOf(tracks);
    final loading = charts.starting || charts.charts.any((c) => c.loading);
    final error = charts.charts
        .where((c) => !c.notHere)
        .map((c) => c.error)
        .nonNulls
        .firstOrNull;
    return PlaylistView(
      id: today,
      sortKey: '',
      heroTag: ShortcutCoverTag(today),
      title: t.home.today,
      coverUrl: cover?.coverLargeUrl ?? cover?.coverUrl,
      coverPreviewUrl: cover?.coverUrl,
      count: tracks.isEmpty ? null : t.playlist.count(n: tracks.length),
      tracks: tracks,
      loading: loading,
      listTools: false,
      ranked: true,
      problem: charts.unreachable.isNotEmpty || tracks.isEmpty && !loading
          ? (
              text:
                  unreachableText(t, charts) ??
                  (error == null
                      ? t.home.error.failed
                      : chartErrorReason(t, error, charts)),
              onRetry: () => charts.unreachable.isEmpty
                  ? unawaited(ref.read(chartsProvider.notifier).refresh())
                  : retryUnreachable(ref, charts),
            )
          : null,
      onPlay: () => playOrPauseTodayHot(context, ref, today),
      onShuffle: () => playTodayHot(context, ref, today, shuffle: true),
    );
  }
}
