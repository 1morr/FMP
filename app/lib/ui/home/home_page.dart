import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/row_selection.dart';
import 'package:fmp/ui/common/table_focus.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/home/chart_section.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁：App 打開在這裡（brief〈第一版的功能〉、根目錄 `DESIGN.md` 第 11 節）。
/// 現在只有排行榜，每個宣告 `charts` 的音源一段；最近播放與歌單有了才加，沒有
/// 內容的整段不出現。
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
  final _focus = FocusNode(debugLabel: 'home charts');
  late final _selectedRow = SelectedRow(_focus);
  late final KeyboardFocus _keyboard;
  final _selection = RowSelection<TrackRef>();

  /// 展開了第 6 名以後的榜（只有一欄時才收著）。
  final _expanded = <String>{};

  /// 上一次畫出來的榜分成幾欄；鍵盤要知道哪些歌看得到。
  var _columns = 1;

  @override
  void initState() {
    super.initState();
    _keyboard = KeyboardFocus(_focus)..addListener(_onKeyboardFocus);
    _scroll.addListener(_updateScrolled);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(chartsProvider.notifier).refreshStale());
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _scrolled.dispose();
    _keyboard.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _updateScrolled() => _scrolled.value = _scroll.offset > _titleGoneOffset;

  /// 畫面上看得到的歌，依 ↑／↓ 的順序：一段接一段，段裡照名次。
  List<Track> _tracks() => [
    for (final source in ref.read(chartsProvider).sources)
      ...?source.chart?.tracks.take(
        ChartSection.shownCount(
          columns: _columns,
          expanded: _expanded.contains(source.manifest.id),
        ),
      ),
  ];

  void _onKeyboardFocus() {
    if (_keyboard.value && _selection.anchor == null) {
      if (_tracks().firstOrNull case final first?) _selection.only(first.ref);
    }
    setState(() {});
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !node.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    final tracks = _tracks();
    final at = tracks.indexWhere((t) => t.ref == _selection.anchor);
    if (isMenuKey(event) && at >= 0) {
      unawaited(
        _selectedRow.openMenu(
          event,
          selection: () => _selection.anchor,
          open: (point) =>
              showTrackActions(context, ref, tracks[at], at: point),
        ),
      );
      return KeyEventResult.handled;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter
          when at >= 0:
        if (event is KeyDownEvent) {
          unawaited(tapTrack(context, ref, tracks[at]));
        }
      case LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowDown
          when tracks.isNotEmpty:
        final to = event.logicalKey == LogicalKeyboardKey.arrowDown
            ? math.min(at + 1, tracks.length - 1)
            : math.max(at - 1, 0);
        setState(() => _selection.only(tracks[to].ref));
        unawaited(_selectedRow.reveal());
      case LogicalKeyboardKey.escape when !_selection.isEmpty:
        setState(_selection.clear);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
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
      onColumns: (columns) => _columns = columns,
      rowState: (track) {
        final anchor = track.ref == _selection.anchor;
        return (
          selected: _selection.contains(track.ref),
          focused: anchor && _keyboard.value,
          selectedRow: anchor ? _selectedRow : null,
        );
      },
      onSelect: (track, {required toggle, required range}) {
        setState(
          () => _selection.click(
            track.ref,
            [for (final t in _tracks()) t.ref],
            toggle: toggle,
            range: range,
          ),
        );
        _focus.requestFocus();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final form = FormFactor.of(context);
    final phone = form.widthClass == WidthClass.narrow;
    final touch = form.density == Density.touch;
    final insets = ShellInsets.of(context);
    final charts = ref.watch(chartsProvider);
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

    Widget page = ListView(
      controller: _scroll,
      // 內容不滿一頁時也拉得動，下拉刷新才用得了。
      physics: const AlwaysScrollableScrollPhysics(),
      // 整頁都留著，不卸掉畫面外的：首頁就這幾段。
      scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
      padding: insets.copyWith(
        left: insets.left - ChartSection.rowInset,
        right: insets.right - ChartSection.rowInset,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ChartSection.rowInset,
          ),
          child: Semantics(
            header: true,
            child: Text(context.t.shell.nav.home, style: context.fmpText.large),
          ),
        ),
        const SizedBox(height: FmpSpace.s6),
        for (final (i, section) in sections.indexed) ...[
          if (i > 0) const SizedBox(height: FmpSpace.s8),
          section,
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
        onRefresh: ref.read(chartsProvider.notifier).refresh,
        child: page,
      );
    } else {
      page = TableFocus(
        node: _focus,
        selectedRow: _selectedRow,
        isEmpty: _tracks().isEmpty,
        onKeyEvent: _onKey,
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
