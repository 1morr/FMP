import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/expanding_rows.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/common/track_list.dart';
import 'package:fmp/ui/home/chart_section.dart';
import 'package:fmp/ui/home/home_list.dart';
import 'package:fmp/ui/home/recent_section.dart';
import 'package:fmp/ui/playlist/recommended_section.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁：App 打開在這裡（brief〈第一版的功能〉、根目錄 `DESIGN.md` 第 11 節）。
/// 最近播放、推薦歌單，接著每個宣告 `charts` 的音源一段榜；自己的歌單有了才加。沒有內容的整段
/// 不出現。
///
/// 每次出現時沒有榜或榜超過 1 小時的音源在背景重抓（ARCHITECTURE〈快取〉）；
/// 觸控下拉強制重抓。點一首就播（決定 0141）；滑鼠密度時整頁的歌是一個 Tab
/// 停點：↑／↓ 選、↩ 播、選單鍵開選單（`table_focus.dart`）。
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  /// 捲過這個位置，大標題就讓進頂列的小標題。
  static const _titleGoneOffset = 40.0;

  final _scroll = ScrollController();
  final _scrolled = ValueNotifier(false);
  late final HomeList _list = TrackListController(
    debugLabel: 'home',
    onPlay: (key) {
      if (_tracksOf([key]).firstOrNull case final track?) {
        unawaited(tapTrack(context, ref, track));
      }
    },
    onMenu: (keys, at) =>
        unawaited(showTrackActions(context, ref, _tracksOf(keys), at: at)),
  );

  /// 展開了第 6 名以後的榜（只有一欄時才收著）。
  final _expanded = <String>{};

  /// 上一次畫出來時分成幾欄；鍵盤要知道哪些歌看得到。
  var _columns = 1;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateScrolled);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(chartsProvider.notifier).refreshStale());
      unawaited(ref.read(recommendationsProvider.notifier).refreshStale());
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _scrolled.dispose();
    _list.dispose();
    super.dispose();
  }

  void _updateScrolled() => _scrolled.value = _scroll.offset > _titleGoneOffset;

  /// 畫面上看得到的歌，依 ↑／↓ 的順序：一段接一段，段裡照名次。
  Map<HomeRow, Track> _tracks() => {
    for (final track
        in ref
            .read(playHistoryProvider)
            .take(RecentSection.shownCount(_columns)))
      (chart: null, track: track.ref): track,
    for (final source in ref.read(chartsProvider).sources)
      for (final track
          in source.chart?.tracks.take(
                ChartSection.shownCount(
                  columns: _columns,
                  expanded: _expanded.contains(source.manifest.id),
                ),
              ) ??
              const <Track>[])
        (chart: source.manifest.id, track: track.ref): track,
  };

  List<HomeRow> _order() => _tracks().keys.toList();

  /// [keys] 的歌，照它的順序；同一首在兩段都選到時只算一次。
  List<Track> _tracksOf(List<HomeRow> keys) {
    final all = _tracks();
    final chosen = [for (final key in keys) ?all[key]];
    return {for (final track in chosen) track.ref: track}.values.toList();
  }

  void _onColumns(int columns) {
    if (columns == _columns) return;
    _columns = columns;
    _list.order = _order();
  }

  Widget _section(SourceChart source) {
    final id = source.manifest.id;
    return ChartSection(
      source: source,
      expanded: _expanded.contains(id),
      onExpand: () => setState(() {
        if (!_expanded.remove(id)) _expanded.add(id);
      }),
      onRetry: () =>
          unawaited(ref.read(chartsProvider.notifier).refresh(only: id)),
      onColumns: _onColumns,
      list: _list,
    );
  }

  @override
  Widget build(BuildContext context) {
    final form = FormFactor.of(context);
    final phone = form.widthClass == WidthClass.narrow;
    final touch = form.density == Density.touch;
    final insets = ShellInsets.of(context);
    final charts = ref.watch(chartsProvider);
    final recent = ref.watch(playHistoryProvider);
    _list.order = _order();
    final sections = [
      if (charts.starting)
        const ChartSection.starting()
      else if (charts.neverLoadedOffline)
        OfflineCharts(
          onRetry: () => unawaited(ref.read(chartsProvider.notifier).refresh()),
        )
      else
        for (final source in charts.sources) _section(source),
    ];

    // 歌的列底比內容寬一點；推薦歌單那一排鋪滿整頁，封面橫捲時從側欄底下過。
    final rows = EdgeInsets.only(
      left: insets.left - ChartSection.rowInset,
      right: insets.right - ChartSection.rowInset,
    );

    Widget page = ListView(
      controller: _scroll,
      // 內容不滿一頁時也拉得動，下拉刷新才用得了。
      physics: const AlwaysScrollableScrollPhysics(),
      // 整頁都留著，不卸掉畫面外的：首頁就這幾段。
      scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
      padding: insets.copyWith(left: 0, right: 0),
      children: [
        Padding(
          padding: EdgeInsets.only(left: insets.left, right: insets.right),
          child: Semantics(
            header: true,
            child: Text(context.t.shell.nav.home, style: context.fmpText.large),
          ),
        ),
        const SizedBox(height: FmpSpace.s6),
        // 第一次聽了歌才出現：高度跟著讓出來。
        ExpandingRows(
          expanded: recent.isNotEmpty,
          child: Padding(
            padding: rows + const EdgeInsets.only(bottom: FmpSpace.s8),
            child: RecentSection(
              tracks: recent,
              onColumns: _onColumns,
              list: _list,
            ),
          ),
        ),
        RecommendedSection(
          insets: insets,
          padding: const EdgeInsets.only(bottom: FmpSpace.s8),
        ),
        for (final (i, section) in sections.indexed) ...[
          if (i > 0) const SizedBox(height: FmpSpace.s8),
          Padding(padding: rows, child: section),
        ],
      ],
    );
    // 視窗拉高、內容變矮時捲動位置會被帶回來，這時捲動位置的 listener 不會
    // 響，要另外聽。
    page = NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.depth == 0) _updateScrolled();
        return false;
      },
      // Tab 走到的按鈕捲到沒被蓋住的地方。
      child: NotificationListener<FocusMovedNotification>(
        onNotification: (moved) {
          revealInPage(moved.target);
          return true;
        },
        child: page,
      ),
    );
    if (touch) {
      page = RefreshIndicator(
        edgeOffset: insets.top - FmpSpace.s6,
        color: context.fmpColors.label2,
        backgroundColor: context.fmpColors.cell,
        onRefresh: () => Future.wait([
          ref.read(chartsProvider.notifier).refresh(),
          ref.read(recommendationsProvider.notifier).refresh(),
        ]),
        child: page,
      );
    } else {
      page = TrackList(
        controller: _list,
        onAction: (action, keys) =>
            unawaited(trackActionRunner(context, ref)(action, _tracksOf(keys))),
        // 頁面裡的按鈕自成一組、排在榜後面，Tab 走到底不會又繞回榜。
        child: FocusTraversalGroup(child: page),
      );
    }
    return Stack(
      children: [
        Positioned.fill(child: page),
        ..._topBar(context, phone: phone),
      ],
    );
  }

  /// 大標題捲出去後，頂列底下淡出內容、淡入小標題。
  List<Widget> _topBar(BuildContext context, {required bool phone}) {
    final colors = context.fmpColors;
    final bar = ShellInsets.topBarOf(context);
    Widget whenScrolled(Widget child) => IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: _scrolled,
        builder: (context, scrolled, child) => ExcludeSemantics(
          excluding: !scrolled,
          child: PreservedFade(opacity: scrolled ? 1 : 0, child: child!),
        ),
        child: child,
      ),
    );
    return [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: bar.top + bar.height + 24,
        child: whenScrolled(
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [colors.bg, colors.bg, colors.bg.withValues(alpha: 0)],
                stops: const [0, .7, 1],
              ),
            ),
          ),
        ),
      ),
      Positioned(
        top: bar.top,
        left: bar.left,
        right: bar.right,
        height: bar.height,
        child: whenScrolled(
          Align(
            alignment: phone ? Alignment.center : Alignment.centerLeft,
            child: Text(
              context.t.shell.nav.home,
              style: TextStyle(
                fontSize: phone ? 17 : 15,
                fontWeight: phone ? FontWeight.w600 : FontWeight.w700,
                letterSpacing: 0,
                color: colors.label,
              ),
            ),
          ),
        ),
      ),
    ];
  }
}
