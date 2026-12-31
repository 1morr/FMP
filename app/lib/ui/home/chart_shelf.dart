import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/fmp_button.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/common/track_list.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/chart_play.dart';
import 'package:fmp/ui/home/home_list.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 榜多久前更新的。
String chartAgeText(Translations t, Duration age) => switch (age) {
  < const Duration(minutes: 1) => t.home.age.now,
  < const Duration(hours: 1) => t.home.age.minutes(n: age.inMinutes),
  < const Duration(days: 1) => t.home.age.hours(n: age.inHours),
  _ => t.home.age.days(n: age.inDays),
};

/// 首頁的排行榜（決定 0170）：一張榜一張卡，列前 [ChartCard.shown] 首，往右一直加，
/// 右邊露出下一張的一小截。沒有網路，或哪個音源連不上，只在標題右邊說一次，附
/// 「重試」；因為連不上而一首都沒有的、這個地區不提供的卡片不出現。
class ChartShelf extends StatelessWidget {
  const ChartShelf({
    super.key,
    required this.charts,
    required this.insets,
    required this.list,
    required this.onRetry,
    required this.onRetryUnreachable,
    this.notHere,
  });

  final ChartsState charts;

  /// 只看一個音源、而它有榜在這個地區不提供時的一句話（[notHereText]）。
  final String? notHere;
  final EdgeInsets insets;
  final HomeList list;

  final void Function(ChartRef only) onRetry;

  /// 標題旁邊那句話的「重試」。
  final VoidCallback onRetryUnreachable;

  static const _gap = FmpSpace.s4;
  static const _touchGap = FmpSpace.s3;
  static const _base = 290.0;
  static const _touchCard = 306.0;

  /// 右邊留給下一張：看得到 28，加上間距。
  static const _peek = 28 + _gap;

  /// 畫得出來的卡片：有榜、正在抓，或說得出為什麼沒有。
  static List<SourceChart> cardsOf(ChartsState charts) => [
    for (final c in charts.charts)
      if (!c.notHere && (c.chart != null || c.error is! NetworkError)) c,
  ];

  static ({int count, double size}) _grid(double width, double slack, int all) {
    final count = math.max(
      1,
      ((width - slack + _gap) / (_base + _gap)).floor(),
    );
    final peek = all > count ? _peek : 0;
    return (count: count, size: (width - peek - _gap * (count - 1)) / count);
  }

  @override
  Widget build(BuildContext context) {
    final touch = FormFactor.of(context).density == Density.touch;
    final cards = cardsOf(charts);
    // 插件還在載入，還不知道有哪些榜：只有骨架。
    final count = charts.starting ? 3 : cards.length;
    return Shelf(
      title: context.t.home.charts,
      insets: insets,
      count: count,
      gap: touch ? _touchGap : _gap,
      touchSize: _touchCard,
      grid: (width, slack) => _grid(width, slack, count),
      onTitle: cards.isEmpty ? null : () => openChart(context, cards.first.ref),
      note: switch (unreachableText(context.t, charts)) {
        final text? => _Note(text: text, onRetry: onRetryUnreachable),
        null => _Note(text: notHere),
      },
      itemBuilder: (context, i, size) => ChartCard(
        key: ValueKey(charts.starting ? i : cards[i].ref),
        source: charts.starting ? null : cards[i],
        width: size,
        list: list,
        onRetry: () => onRetry(cards[i].ref),
      ),
    );
  }
}

/// 標題右邊的一句話，例如「沒有網路」，淡入淡出；一行放不下時換行，再放不下才截斷。
/// 再試有用的才有「重試」。
class _Note extends StatelessWidget {
  const _Note({required this.text, this.onRetry});

  final String? text;
  final VoidCallback? onRetry;

  static TextStyle _style(BuildContext context) => context.fmpText.sub.copyWith(
    letterSpacing: 0,
    color: context.fmpColors.label2,
  );

  /// 標題那一列的高度放得下幾行，最多兩行。
  static int _linesIn(BuildContext context, double height) {
    final style = _style(context);
    final line = MediaQuery.textScalerOf(context)
        .scale(style.fontSize! * (style.height ?? 1.3));
    return 2 * line <= height ? 2 : 1;
  }

  @override
  Widget build(BuildContext context) => PreservedSwitcher(
    alignment: Alignment.centerRight,
    child: text == null
        ? const SizedBox.shrink()
        : Row(
            key: ValueKey(text),
            mainAxisSize: MainAxisSize.min,
            spacing: FmpSpace.s3,
            children: [
              Flexible(
                child: LayoutBuilder(
                  builder: (context, box) => Text(
                    text!,
                    maxLines: _linesIn(context, box.maxHeight),
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: _style(context),
                  ),
                ),
              ),
              if (onRetry case final retry?)
                FmpButton(
                  label: context.t.search.error.retry,
                  size: FmpButtonSize.small,
                  onTap: retry,
                ),
            ],
          ),
  );
}

/// 一張榜的卡片：音源符號與榜名、前三首。點榜名那一列打開整張榜。多久前更新的與播放
/// 鈕平常沒有，滑鼠移上去或鍵盤停在上面才出現；更新失敗時一直寫著多久前（沒有網路
/// 除外，那已經在標題旁邊說了）。正在播這張榜時右上角是等化器。
class ChartCard extends ConsumerStatefulWidget {
  const ChartCard({
    super.key,
    required this.source,
    required this.width,
    required this.list,
    required this.onRetry,
  });

  /// null 是插件還在載入。
  final SourceChart? source;
  final double width;
  final HomeList list;
  final VoidCallback onRetry;

  /// 卡片上列幾首。
  static const shown = 3;

  static const _radius = 14.0;
  static const _header = 32.0;
  static const _playSize = 32.0;

  /// 每一列一樣高；系統的字放得很大時跟著變高，歌名一行和作者才放得下。
  static double _rowHeight(BuildContext context, {required bool touch}) =>
      math.max(touch ? 64 : 56, TrackRow.leastHeightOf(context, touch: touch));

  static double _headerHeight(BuildContext context) =>
      math.max(_header, MediaQuery.textScalerOf(context).scale(20));

  @override
  ConsumerState<ChartCard> createState() => _ChartCardState();
}

class _ChartCardState extends ConsumerState<ChartCard> {
  bool _hovered = false;
  bool _focused = false;

  /// 滑鼠在卡上，或鍵盤停在卡上；觸控沒有。
  bool get _aimed =>
      FormFactor.of(context).density == Density.pointer &&
      (_hovered ||
          _focused &&
              FocusManager.instance.highlightMode ==
                  FocusHighlightMode.traditional);

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    final source = widget.source;
    final chart = source?.chart;
    final error = source?.error;
    final row = ChartCard._rowHeight(context, touch: touch);
    final Widget body;
    if (chart != null) {
      body = Column(
        children: [
          for (final (i, track) in chart.tracks.take(ChartCard.shown).indexed)
            _row(source!, i, track, row, touch: touch),
        ],
      );
    } else if (source != null && error != null) {
      body = _Failed(source: source, error: error, onRetry: widget.onRetry);
    } else {
      body = Column(
        children: [
          for (var i = 0; i < ChartCard.shown; i++)
            _SkeletonRow(
              key: ValueKey(('chart skeleton', i + 1)),
              rank: i + 1,
              height: row,
              touch: touch,
            ),
        ],
      );
    }
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      // 寬度不放進會動的那一層：拖視窗時要馬上跟上。
      child: SizedBox(
        width: widget.width,
        child: AnimatedContainer(
          duration: FmpMotion.fast,
          padding: const EdgeInsets.fromLTRB(
            FmpSpace.s2,
            0,
            FmpSpace.s2,
            FmpSpace.s2,
          ),
          decoration: BoxDecoration(
            color: _hovered && !touch ? colors.cardHover : colors.card,
            borderRadius: BorderRadius.circular(ChartCard._radius),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: FmpSpace.s4 + ChartCard._headerHeight(context),
                child: source == null ? null : _title(source),
              ),
              const SizedBox(height: FmpSpace.s1),
              SizedBox(
                height: ChartCard.shown * row,
                child: PreservedSwitcher(
                  fit: StackFit.expand,
                  child: KeyedSubtree(
                    key: ValueKey((chart?.fetchedAt, error != null)),
                    child: body,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _title(SourceChart source) {
    final colors = context.fmpColors;
    final chart = source.chart;
    final failed = source.error != null && source.error is! NetworkError;
    final showAge = failed || _aimed;
    final now = ref.watch(sourceStateProvider(source.ref));
    final title = Row(
      spacing: FmpSpace.s2,
      children: [
        SourceMarkIcon(pluginId: source.manifest.id, size: 18),
        Flexible(
          child: Semantics(
            header: true,
            child: Text(
              chartTitleOf(context, source),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                height: 20 / 15,
                fontWeight: FontWeight.w700,
                letterSpacing: 0,
                color: colors.label,
              ),
            ),
          ),
        ),
        // 看不到時不佔寬度，榜名才寫得完整。
        if (chart != null)
          AnimatedAlign(
            alignment: Alignment.centerLeft,
            widthFactor: showAge ? 1 : 0,
            duration: FmpMotion.reduced(context)
                ? Duration.zero
                : FmpMotion.fast,
            child: PreservedFade(
              opacity: showAge ? 1 : 0,
              duration: FmpMotion.fast,
              child: Text(
                chartAgeText(
                  context.t,
                  ref.watch(chartsClockProvider)().difference(chart.fetchedAt),
                ),
                maxLines: 1,
                style: context.fmpText.sub.copyWith(
                  fontSize: 12,
                  letterSpacing: 0,
                  color: colors.label2,
                ),
              ),
            ),
          ),
      ],
    );
    // 焦點在榜名或播放鈕上。
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: Stack(
        children: [
          Positioned.fill(
            child: ShellButton(
              onTap: () => openChart(context, source.ref),
              focusRadius: ChartCard._radius,
              focusInset: true,
              builder: (_, _) => Padding(
                padding: const EdgeInsets.fromLTRB(
                  FmpSpace.s2,
                  FmpSpace.s4,
                  ChartCard._playSize + FmpSpace.s2,
                  0,
                ),
                child: title,
              ),
            ),
          ),
          if (chart != null)
            Positioned(
              top: FmpSpace.s4,
              right: 0,
              child: _CardPlay(
                now: now,
                aimed: _aimed,
                onTap: () => playOrPauseChart(context, ref, source),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(
    SourceChart source,
    int i,
    Track track,
    double height, {
    required bool touch,
  }) {
    final list = widget.list;
    final HomeRow id = (chart: source.ref, track: track.ref);
    return TrackListRow(
      key: ValueKey(('chart', i, track.ref)),
      controller: list,
      id: id,
      builder: (context, state) => TrackRow(
        track: track,
        rank: i + 1,
        height: height,
        showDuration: false,
        coverTag: track == chartCoverOf(source)
            ? PlaylistCoverTag(source.ref)
            : null,
        hoverColor: context.fmpColors.fill,
        focusInset: true,
        selected: state.selected,
        focused: state.focused,
        selectedRow: state.selectedRow,
        actions: [
          Builder(
            builder: (context) => PlainIconButton(
              icon: FmpIcons.more,
              tooltip: context.t.queue.more,
              size: TrackRow.actionSize,
              onTap: () {
                final box = context.findRenderObject()! as RenderBox;
                list.openMenu(
                  id,
                  box.localToGlobal(box.size.bottomRight(Offset.zero)),
                );
              },
            ),
          ),
        ],
        onMenu: touch ? null : (at) => list.openMenu(id, at),
        onSelect: ({required toggle, required range}) =>
            list.click(id, toggle: toggle, range: range),
      ),
    );
  }
}

/// 榜卡右上角：移上去是播放或暫停，平常只有正在播時的等化器；沒有底色。
class _CardPlay extends StatelessWidget {
  const _CardPlay({
    required this.now,
    required this.aimed,
    required this.onTap,
  });

  final NowState? now;
  final bool aimed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = context.fmpColors.label;
    final t = context.t;
    final playing = now == NowState.playing;
    final label = playing ? t.nowPlaying.pause : t.nowPlaying.play;
    final Widget glyph = switch (now) {
      NowState.loading => LoadingRing(size: 18, color: ink),
      NowState.playing || NowState.paused when !aimed => Equalizer(
        playing: playing,
        label: t.queue.nowPlaying,
      ),
      NowState.playing => FmpIcon(FmpIcons.pause, size: 18, color: ink),
      _ => FmpIcon(FmpIcons.play, size: 18, color: ink),
    };
    return PreservedFade(
      opacity: aimed || now != null ? 1 : 0,
      duration: FmpMotion.fast,
      child: IgnorePointer(
        ignoring: !aimed,
        // 平常看不到；鍵盤停在這張卡上才出現，再按一次 Tab 到它。
        child: ExcludeFocus(
          excluding: !aimed,
          child: ShellButton(
            onTap: onTap,
            tooltip: label,
            label: label,
            focusRadius: 999,
            pressScale: FmpMotion.iconPressScale,
            builder: (_, _) => SizedBox.square(
              dimension: ChartCard._playSize,
              child: Center(child: glyph),
            ),
          ),
        ),
      ),
    );
  }
}

/// 從沒抓到過、這次也抓不到：原因與「重試」（只重抓這張）。
class _Failed extends StatelessWidget {
  const _Failed({
    required this.source,
    required this.error,
    required this.onRetry,
  });

  final SourceChart source;
  final AppError error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s4),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            chartErrorReason(
              t,
              error,
              const ChartsState(),
              source: source.manifest.name,
            ),
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: context.fmpText.sub.copyWith(
              letterSpacing: 0,
              color: context.fmpColors.label2,
            ),
          ),
          const SizedBox(height: FmpSpace.s2),
          FmpButton(
            label: t.search.error.retry,
            size: FmpButtonSize.small,
            touchTarget: true,
            onTap: onRetry,
          ),
        ],
      ),
    );
  }
}

/// 載入中的一列：名次先出現，封面與兩行字是灰塊，位置同 [TrackRow]。
class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow({
    super.key,
    required this.rank,
    required this.height,
    required this.touch,
  });

  final int rank;
  final double height;
  final bool touch;

  static const _widths = [.72, .55, .80];

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final width = _widths[(rank - 1) % _widths.length];
    Widget block(double height, double factor) => FractionallySizedBox(
      widthFactor: factor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: colors.fill,
          borderRadius: BorderRadius.circular(6),
        ),
      ),
    );
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s2),
      child: Row(
        children: [
          SizedBox(
            width: TrackRow.rankWidth,
            child: Text(
              '$rank',
              maxLines: 1,
              style: TextStyle(
                fontSize: 13,
                letterSpacing: 0,
                color: colors.label4,
              ).tabular,
            ),
          ),
          Container(
            width: TrackRow.coverOf(touch: touch),
            height: TrackRow.coverOf(touch: touch),
            decoration: BoxDecoration(
              color: colors.fill,
              borderRadius: BorderRadius.circular(
                context.fmpMetrics.radii.thumbnail,
              ),
            ),
          ),
          const SizedBox(width: FmpSpace.s3),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: FmpSpace.s2,
              children: [block(12, width), block(10, width - .3)],
            ),
          ),
        ],
      ),
    );
  }
}
