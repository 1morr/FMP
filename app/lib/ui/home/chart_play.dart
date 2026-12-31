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
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/playlist/play_playlist.dart';
import 'package:fmp/ui/search/search_parts.dart' show searchErrorReason;
import 'package:fmp/ui/toast/toast.dart';

/// 榜名，照 App 的語言（ADR 0039）。
String chartTitleOf(BuildContext context, SourceChart chart) =>
    chart.declaration.title(context.t.$meta.locale.languageTag);

/// 這張榜是什麼的一句話，照 App 的語言；插件沒宣告是 null。
String? chartDescriptionOf(BuildContext context, SourceChart chart) =>
    chart.declaration.description(context.t.$meta.locale.languageTag);

/// 前面加上音源名的榜名：旁邊沒有音源符號時用。
String fullChartTitleOf(BuildContext context, SourceChart chart) {
  final source = sourceNameOf(chart.manifest);
  final title = chartTitleOf(context, chart);
  // 中文字之間不空格，碰到英文字母才空。
  final latin = RegExp('[A-Za-z0-9]');
  final gap =
      source.contains(RegExp(r'[A-Za-z0-9]$')) || title.startsWith(latin)
      ? ' '
      : '';
  return '$source$gap$title';
}

String sourceNameOf(PluginManifest source) => source.mark?.short ?? source.name;

/// 連不到音源時的一句話：全部都連不到是沒有網路，不然寫是哪幾個；都連得到是 null。
String? unreachableText(Translations t, ChartsState charts) =>
    charts.unreachable.isEmpty
    ? null
    : charts.offline
    ? t.home.offline
    : t.home.unreachable(
        sources: charts.unreachable.map(sourceNameOf).join(t.home.sourceJoin),
      );

/// 這個地區不提供的榜，一句話；都有提供是 null。再試也一樣，旁邊不放「重試」。
String? notHereText(Translations t, ChartsState charts) {
  final services = {
    for (final c in charts.charts)
      if (c.notHere) c.declaration.service ?? c.manifest.name,
  };
  return services.isEmpty
      ? null
      : t.home.notHere(services: services.join(t.home.sourceJoin));
}

/// [unreachableText] 旁邊的「重試」：只重抓連不到的音源；回傳是哪些，null 是全部。
Set<String>? retryUnreachable(WidgetRef ref, ChartsState charts) {
  final sources = charts.offline
      ? null
      : {for (final source in charts.unreachable) source.id};
  unawaited(ref.read(chartsProvider.notifier).refresh(sources: sources));
  return sources;
}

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
  final title = fullChartTitleOf(context, chart);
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
        .then(_tell(context, title, source: chart.manifest)),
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
      .then(_tell(context, context.t.home.today)),
);

void playOrPauseTodayHot(BuildContext context, WidgetRef ref, TodayHot today) =>
    playOrPauseSource(ref, today, () => playTodayHot(context, ref, today));

/// 播不了時的提示；畫面那時可能已經關掉，先拿好要用的東西。
void Function(AppError?) _tell(
  BuildContext context,
  String title, {
  PluginManifest? source,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  return (error) {
    if (error == null) return;
    container
        .read(toastProvider.notifier)
        .show(
          ToastMessage(
            t.playlist.notPlayed(
              title: title,
              reason: chartErrorReason(
                t,
                error,
                container.read(chartsProvider).only(source?.id),
                source: source?.name,
              ),
            ),
            icon: FmpIcons.warn,
          ),
        );
  };
}

/// 榜抓不到、播不了的原因，一句話；[charts] 是那個音源的榜，[source] 是它的名稱。
String chartErrorReason(
  Translations t,
  AppError error,
  ChartsState charts, {
  String? source,
}) => switch (error) {
  NetworkError() => unreachableText(t, charts) ?? t.home.offline,
  Unavailable(reason: UnavailableReason.region) =>
    notHereText(t, charts) ?? t.home.error.failed,
  RateLimited() when source != null => searchErrorReason(t, error, source),
  Unavailable() => t.home.error.nothingPlayable,
  _ => t.home.error.failed,
};
