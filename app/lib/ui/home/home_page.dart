import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/home_source.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/charts/charts_upkeep.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/expanding_rows.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/selection_action_bar.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/common/track_list.dart';
import 'package:fmp/ui/home/chart_play.dart';
import 'package:fmp/ui/home/chart_shelf.dart';
import 'package:fmp/ui/home/home_list.dart';
import 'package:fmp/ui/home/home_source.dart';
import 'package:fmp/ui/home/recent_section.dart';
import 'package:fmp/ui/home/shortcuts.dart';
import 'package:fmp/ui/playlist/recommended_section.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁：App 打開在這裡（決定 0170）。由上到下是標題與切換音源、隨心聽與捷徑、推薦歌單、
/// 排行榜、最近播放；沒有內容的整段不出現。
///
/// 每次出現時沒有榜或榜超過 1 小時的在背景重抓（ARCHITECTURE〈快取〉），網路恢復與
/// 切回 App 時也是；觸控下拉強制重抓。點一首就播（決定 0141）。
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

  late final HomeList _chartList = _newList(
    'home charts',
    (anchor, event) =>
        moveInGrid(_chartList, anchor, event, across: ChartCard.shown, down: 1),
  );
  late final HomeList _recentList = _newList(
    'home recent',
    (anchor, event) =>
        moveInGrid(_recentList, anchor, event, across: 1, down: _columns),
  );

  /// 兩張清單各自上次選了什麼；選取變了才看要不要清掉另一張的。
  final _picked = <HomeList, List<HomeRow>>{};

  /// 正在用 ⌘ 或 ⇧ 點選：兩張清單的選取可以一起留著。
  bool _adding = false;

  /// 最近播放分成幾欄；鍵盤要知道哪些歌看得到。
  var _columns = 1;

  HomeList _newList(
    String label,
    KeyEventResult Function(HomeRow anchor, KeyEvent event) onKey,
  ) {
    late final HomeList list;
    list = _HomeTrackList(
      debugLabel: label,
      onKey: onKey,
      onPlay: (key) {
        if (_tracksOf([key]).firstOrNull case final track?) {
          unawaited(tapTrack(context, ref, track));
        }
      },
      onMenu: (_, at) => unawaited(
        showTrackActions(context, ref, _tracksOf(_selected), at: at),
      ),
      onAdding: (adding) => _adding = adding,
    );
    return list..addListener(() => _keepOneSelection(list));
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateScrolled);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(recommendationsProvider.notifier).refreshStale());
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _scrolled.dispose();
    _chartList.dispose();
    _recentList.dispose();
    super.dispose();
  }

  void _updateScrolled() => _scrolled.value = _scroll.offset > _titleGoneOffset;

  /// 用鍵盤或右鍵只選了一張清單裡的歌：另一張的就不再選著。
  void _keepOneSelection(HomeList list) {
    final now = list.selected;
    final changed = !listEquals(now, _picked[list] ?? const []);
    _picked[list] = now;
    if (!changed || now.isEmpty || _adding) return;
    (list == _chartList ? _recentList : _chartList).clear();
  }

  List<HomeRow> get _selected => [
    ..._chartList.selected,
    ..._recentList.selected,
  ];

  void _clearSelection() {
    _chartList.clear();
    _recentList.clear();
  }

  /// 首頁有東西可看的音源，照榜的順序。
  static List<PluginManifest> _sourcesOf(ChartsState charts) =>
      {for (final c in charts.charts) c.manifest.id: c.manifest}.values
          .toList();

  /// 現在這個音源的榜與最近播放。
  ({ChartsState charts, List<Track> recent}) _shown() {
    final all = ref.read(chartsProvider);
    final source = shownSourceOf(all, ref.read(homeSourceProvider));
    return (
      charts: all.only(source),
      recent: [
        for (final track in ref.read(playHistoryProvider))
          if (source == null || track.ref.pluginId == source) track,
      ],
    );
  }

  /// 榜卡與最近播放上看得到的歌，各依畫面的順序。
  (Map<HomeRow, Track>, Map<HomeRow, Track>) _tracks() {
    final (:charts, :recent) = _shown();
    return (
      {
        for (final card in ChartShelf.cardsOf(charts))
          for (final track
              in card.chart?.tracks.take(ChartCard.shown) ?? const <Track>[])
            (chart: card.ref, track: track.ref): track,
      },
      {
        for (final track in recent.take(RecentSection.shownCount(_columns)))
          (chart: null, track: track.ref): track,
      },
    );
  }

  void _updateOrder() {
    final (charts, recent) = _tracks();
    _chartList.order = charts.keys.toList();
    _recentList.order = recent.keys.toList();
  }

  /// [keys] 的歌，照它的順序；同一首在兩處都選到時只算一次。
  List<Track> _tracksOf(List<HomeRow> keys) {
    final (charts, recent) = _tracks();
    final chosen = [for (final key in keys) ?(charts[key] ?? recent[key])];
    return {for (final track in chosen) track.ref: track}.values.toList();
  }

  /// 重抓連不到的音源，推薦歌單也一起（決定 0170）。
  void _retryUnreachable() {
    final sources = retryUnreachable(ref, _shown().charts);
    final recommendations = ref.read(recommendationsProvider.notifier);
    for (final only in sources ?? {null}) {
      unawaited(recommendations.refresh(only: only));
    }
  }

  void _onColumns(int columns) {
    if (columns == _columns) return;
    _columns = columns;
    _updateOrder();
  }

  @override
  Widget build(BuildContext context) {
    keepChartsFresh(context, ref);
    // 有音源又連得到了：推薦歌單也補抓。
    ref.listen(chartsProvider.select((s) => s.unreachable.length), (
      before,
      now,
    ) {
      if (now < (before ?? 0)) {
        unawaited(ref.read(recommendationsProvider.notifier).refreshStale());
      }
    });
    final form = FormFactor.of(context);
    final phone = form.widthClass == WidthClass.narrow;
    final touch = form.density == Density.touch;
    final insets = ShellInsets.of(context);
    final all = ref.watch(chartsProvider);
    final sources = _sourcesOf(all);
    final source = shownSourceOf(all, ref.watch(homeSourceProvider));
    ref.watch(playHistoryProvider);
    final (:charts, :recent) = _shown();
    _updateOrder();

    // 榜那一排鋪滿整頁，橫捲時從側欄底下過；歌的列底比內容寬一點。
    final sides = EdgeInsets.only(left: insets.left, right: insets.right);
    final rows = EdgeInsets.only(
      left: insets.left - RecentSection.rowInset,
      right: insets.right - RecentSection.rowInset,
    );
    Widget page = ListView(
      controller: _scroll,
      // 內容不滿一頁時也拉得動，下拉刷新才用得了。
      physics: const AlwaysScrollableScrollPhysics(),
      // 整頁都留著，不卸掉畫面外的：首頁就這幾段。
      scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
      padding: insets.copyWith(left: 0, right: 0),
      children: [
        _heading(sources, source, sides, phone: phone),
        const SizedBox(height: FmpSpace.s6),
        HomeTop(
          source: source,
          charts: charts,
          padding: sides + const EdgeInsets.only(bottom: FmpSpace.s8),
        ),
        RecommendedSection(
          insets: insets,
          source: source,
          padding: const EdgeInsets.only(bottom: FmpSpace.s8),
        ),
        if (charts.starting || charts.charts.isNotEmpty) ...[
          _list(
            _chartList,
            touch: touch,
            child: PreservedSwitcher(
              child: ChartShelf(
                key: ValueKey(source),
                charts: charts,
                insets: insets,
                list: _chartList,
                onRetry: (only) => unawaited(
                  ref.read(chartsProvider.notifier).refresh(only: only),
                ),
                onRetryUnreachable: _retryUnreachable,
                notHere: source == null ? null : notHereText(context.t, charts),
              ),
            ),
          ),
          const SizedBox(height: FmpSpace.s8),
        ],
        // 第一次聽了歌才出現：高度跟著讓出來。
        ExpandingRows(
          expanded: recent.isNotEmpty,
          child: Padding(
            padding: rows,
            child: _list(
              _recentList,
              touch: touch,
              child: RecentSection(
                tracks: recent,
                onColumns: _onColumns,
                list: _recentList,
              ),
            ),
          ),
        ),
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
    }
    return Stack(
      children: [
        Positioned.fill(child: FocusTraversalGroup(child: page)),
        if (!touch) Positioned.fill(child: _selectionBar()),
        ..._topBar(context, phone: phone),
      ],
    );
  }

  /// 桌面的清單是一個 Tab 停點；裡面的標題、箭頭、卡片排在歌前面，照畫面由上到下。
  Widget _list(HomeList list, {required bool touch, required Widget child}) =>
      touch
      ? child
      : FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: FocusTraversalOrder(
            order: const NumericFocusOrder(2),
            child: TrackList(
              controller: list,
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(1),
                child: FocusTraversalGroup(child: child),
              ),
            ),
          ),
        );

  /// 大標題與切換音源；手機的在標題下面一列，放不下時橫著捲。
  Widget _heading(
    List<PluginManifest> sources,
    String? source,
    EdgeInsets sides, {
    required bool phone,
  }) {
    final title = Semantics(
      header: true,
      child: Text(context.t.shell.nav.home, style: context.fmpText.large),
    );
    if (sources.length < 2) return Padding(padding: sides, child: title);
    Widget filter(double width) =>
        HomeSourceFilter(sources: sources, selected: source, width: width);
    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: FmpSpace.s2,
        children: [
          Padding(padding: sides, child: title),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: sides,
            child: filter(double.infinity),
          ),
        ],
      );
    }
    return Padding(
      padding: sides,
      child: LayoutBuilder(
        builder: (context, box) => Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: FmpSpace.s4,
          children: [
            title,
            // 標題最多佔三分之一。
            Flexible(child: filter(box.maxWidth * 2 / 3)),
          ],
        ),
      ),
    );
  }

  /// 兩張清單一共選到兩首以上就浮出動作列；按了動作就清掉選取。
  Widget _selectionBar() => ListenableBuilder(
    listenable: Listenable.merge([_chartList, _recentList]),
    builder: (context, _) {
      final count = _chartList.count + _recentList.count;
      return SelectionBarSlot(
        bar: count < 2
            ? null
            : SelectionActionBar(
                key: const ValueKey('selection bar'),
                count: count,
                onAction: (action, from) {
                  final tracks = _tracksOf(_selected);
                  final run = trackActionRunner(context, ref, from: from);
                  unawaited(
                    runOnSelection(
                      action,
                      () => run(action, tracks),
                      clear: () {
                        if (mounted) _clearSelection();
                      },
                    ),
                  );
                },
                onClear: _clearSelection,
              ),
      );
    },
  );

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

/// 首頁的清單：⌘ 或 ⇧ 點的時候說一聲，另一張清單的選取才留得住。
class _HomeTrackList extends TrackListController<HomeRow> {
  _HomeTrackList({
    required super.onPlay,
    required super.onMenu,
    required super.onKey,
    required super.debugLabel,
    required this.onAdding,
  });

  final ValueChanged<bool> onAdding;

  @override
  void click(HomeRow key, {required bool toggle, required bool range}) {
    onAdding(true);
    super.click(key, toggle: toggle, range: range);
    onAdding(false);
  }
}
