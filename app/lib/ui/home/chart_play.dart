import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/charts/play_chart.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/ui/playlist/play_playlist.dart';
import 'package:fmp/ui/search/search_parts.dart' show searchErrorReason;
import 'package:fmp/ui/toast/toast.dart';

/// 榜名，照 App 的語言（ADR 0039）。
String chartTitleOf(BuildContext context, SourceChart chart) =>
    chart.declaration.title(context.t.$meta.locale.languageTag);

/// 榜的封面：第一首有封面的那首。卡片上移過去的也是它。
Track? chartCoverOf(SourceChart chart) =>
    chart.chart?.tracks.where((t) => t.coverUrl != null).firstOrNull;

/// 「今日熱門」的封面：不用第一首，那是某一張榜的封面。
Track? todayCoverOf(List<Track> tracks) {
  final covered = [
    for (final track in tracks.take(10))
      if (track.coverUrl != null) track,
  ];
  return covered.elementAtOrNull(4) ?? covered.lastOrNull;
}

/// 播 [chart] 整張，並記一次；播不了時提示。
void playChart(
  BuildContext context,
  WidgetRef ref,
  SourceChart chart, {
  bool shuffle = false,
}) {
  final title = chartTitleOf(context, chart);
  final cover = chartCoverOf(chart);
  final plays = ref.read(listPlaysProvider.notifier);
  unawaited(
    ref
        .read(playChartProvider)
        .chart(
          chart.ref,
          shuffle: shuffle,
          onStarted: () => plays.record(
            chart.ref,
            title: title,
            coverUrl: cover?.coverUrl,
            coverLargeUrl: cover?.coverLargeUrl,
          ),
        )
        .then(_tell(ref, title, chart.manifest.name)),
  );
}

void playOrPauseChart(BuildContext context, WidgetRef ref, SourceChart chart) =>
    playOrPauseSource(ref, chart.ref, () => playChart(context, ref, chart));

void playTodayHot(
  BuildContext context,
  WidgetRef ref,
  TodayHot today, {
  bool shuffle = false,
}) => unawaited(
  ref
      .read(playChartProvider)
      .today(today, shuffle: shuffle)
      .then(_tell(ref, context.t.home.today, '')),
);

void playOrPauseTodayHot(BuildContext context, WidgetRef ref, TodayHot today) =>
    playOrPauseSource(ref, today, () => playTodayHot(context, ref, today));

/// 播不了時的提示；畫面那時可能已經關掉，先拿好要用的東西。
void Function(AppError?) _tell(WidgetRef ref, String title, String source) {
  final toasts = ref.read(toastProvider.notifier);
  return (error) {
    if (error == null) return;
    toasts.show(
      ToastMessage(
        t.playlist.notPlayed(
          title: title,
          reason: chartErrorReason(t, error, source),
        ),
        icon: FmpIcons.warn,
      ),
    );
  };
}

/// 榜抓不到、播不了的原因，一句話；[source] 是音源名稱。
String chartErrorReason(Translations t, AppError error, String source) =>
    switch (error) {
      NetworkError() => t.home.offline,
      RateLimited() when source.isNotEmpty => searchErrorReason(
        t,
        error,
        source,
      ),
      Unavailable() => t.home.error.nothingPlayable,
      _ => t.home.error.failed,
    };
