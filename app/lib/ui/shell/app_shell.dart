import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/router.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/window_chrome.dart';
import 'package:fmp/platform/window_drag.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/inert.dart';
import 'package:fmp/ui/common/selection_action_bar.dart';
import 'package:fmp/ui/now_playing/transport_bar.dart';
import 'package:fmp/ui/search/search_query.dart';
import 'package:fmp/ui/library/library_page.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/shell/caption_buttons.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/nav_rail.dart';
import 'package:fmp/ui/shell/phone_dock.dart';
import 'package:fmp/ui/shell/queue_panel.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:fmp/ui/shell/side_bar.dart';
import 'package:fmp/ui/toast/toast_layer.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fmp/ui/common/motion.dart';

/// 桌面與中寬度內容底部讓給播放膠囊的高度（膠囊 64、離底 16，再留一點）。
const double _transportInset = 120;

/// 提示和它下面的迷你播放器或播放膠囊之間的距離。
const double _toastGap = 12;

/// App 的外殼（`docs/design/DESIGN.md`〈外殼〉）：導覽浮在 [child]（目前路由的頁面）
/// 上面，依寬度分級換版面：窄是底部 dock，中是左側玻璃細欄，寬是左側玻璃
/// 側欄加右側的佇列面板。
///
/// 導覽：分頁用 `go` 換掉整疊；搜尋用 `push` 疊在目前的分頁上，返回就回到
/// 那個分頁。非首頁的分頁按系統返回回首頁，首頁再返回才離開 App。
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.location, required this.child});

  /// 目前路由的路徑。
  final String location;
  final Widget child;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with TickerProviderStateMixin {
  /// 進搜尋前最後在的分頁：手機搜尋模式的左圓鈕顯示它。
  late Destination _lastTab = _tabOrHome(Destination.of(widget.location));

  /// 寬級的佇列面板；設定頁預設收起（`docs/design/DESIGN.md`〈桌面〉）。
  bool _panelOpen = true;
  bool _settingsPanelOpen = false;

  /// 中寬度浮出的佇列面板。
  bool _floating = false;

  /// 正在拖的面板寬度；放開才存（[queuePanelWidthProvider]）。
  double? _draggedWidth;

  /// 佇列面板叫出與收起的過場（`docs/design/DESIGN.md`〈動態〉的 morph）：0 收起、
  /// 1 打開。寬級的常駐面板一個、中寬度的浮動面板一個。減少動態效果時照樣
  /// 跑完整長度（[AnimationBehavior.preserve]；預設會縮成 1/20，淡入淡出就
  /// 看不到了），只是不位移（[_panelLerp]、[_panelMotion]）。
  late final _dockMotion = AnimationController(
    vsync: this,
    duration: FmpMotion.morph,
    value: _panelVisible ? 1 : 0,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final _floatMotion = AnimationController(
    vsync: this,
    duration: FmpMotion.morph,
    animationBehavior: AnimationBehavior.preserve,
  );

  /// 收起時曲線反過來用，兩個方向都是先快後慢、停得很輕。
  late final _dock = CurvedAnimation(
    parent: _dockMotion,
    curve: FmpMotion.morphCurve,
    reverseCurve: FmpMotion.morphCurve.flipped,
  );
  late final _float = CurvedAnimation(
    parent: _floatMotion,
    curve: FmpMotion.morphCurve,
    reverseCurve: FmpMotion.morphCurve.flipped,
  );

  /// 浮出的面板打開時拿焦點，Esc 才關得掉：焦點已經在別處時
  /// `autofocus` 不會搶過來。
  final _floatingFocus = FocusNode(debugLabel: 'floating queue');

  @override
  void initState() {
    super.initState();
    // 中寬度用不到它；不先建好，關掉時才建會來不及讀設定。
    _dock;
  }

  @override
  void dispose() {
    _dock.dispose();
    _float.dispose();
    _dockMotion.dispose();
    _floatMotion.dispose();
    _floatingFocus.dispose();
    super.dispose();
  }

  void _openFloating() {
    setState(() => _floating = true);
    _floatMotion.forward();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _floating) _floatingFocus.requestFocus();
    });
  }

  void _closeFloating() {
    setState(() => _floating = false);
    _floatMotion.reverse();
  }

  Destination get _current => Destination.of(widget.location);

  /// 正開著的自己的歌單：側欄亮的是它，不是音樂庫。
  LocalPlaylistRef? get _playlist => localPlaylistAt(widget.location);

  /// 細欄的「＋」：到音樂庫，在第一格打名字。
  void _createInLibrary() {
    ref.read(createPlaylistRequestProvider.notifier).request();
    _select(Destination.library);
  }

  static Destination _tabOrHome(Destination d) =>
      d == Destination.search ? Destination.home : d;

  @override
  void didUpdateWidget(AppShell old) {
    super.didUpdateWidget(old);
    if (_current != Destination.search) _lastTab = _current;
    // 換分頁直接換（`DESIGN.md`〈狀態變化對照〉刻意不動）：進出設定頁時面板跟著
    // 那一頁記得的開合，不跑過場。
    if (Destination.of(old.location) != _current) {
      _dockMotion.value = _panelVisible ? 1 : 0;
    }
  }

  void _select(Destination d) {
    if (d == Destination.search) return _openSearch();
    // 從分頁打開的歌單頁也算在那個分頁裡，再點一次就回到分頁。
    if (d.path == widget.location) return;
    context.go(d.path);
  }

  void _openSearch() {
    if (_current == Destination.search) return;
    context.push(Destination.search.path);
  }

  void _leaveSearch() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(_lastTab.path);
    }
  }

  void _focusSearch() {
    _openSearch();
    ref.read(searchFocusRequestProvider.notifier).request();
  }

  /// 寬級的面板現在該不該在：沒有在播的歌時一律不在。
  bool get _panelVisible =>
      (_current == Destination.settings ? _settingsPanelOpen : _panelOpen) &&
      ref.read(playbackProvider) != null;

  void _setPanel(bool open) {
    setState(() {
      if (_current == Destination.settings) {
        _settingsPanelOpen = open;
      } else {
        _panelOpen = open;
      }
    });
    _panelVisible ? _dockMotion.forward() : _dockMotion.reverse();
  }

  /// 播放列的佇列鈕：開關面板。
  void _togglePanel() {
    if (FormFactor.of(context).widthClass == WidthClass.wide) {
      _setPanel(!_panelVisible);
    } else {
      _floating ? _closeFloating() : _openFloating();
    }
  }

  /// 讓使用者看到佇列（提示的「看佇列」）：播放頁開著時在播放頁裡；手機的
  /// 佇列就在播放頁（決定 0139）；其他寬度叫出面板。
  void _showQueue() {
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    final playerOpen =
        GoRouter.of(context)
            .routerDelegate
            .currentConfiguration
            .last
            .matchedLocation ==
        playerPath;
    if (phone || playerOpen) {
      ref.read(playerQueueRequestProvider.notifier).request();
      if (!playerOpen) unawaited(context.push(playerPath));
    } else if (FormFactor.of(context).widthClass == WidthClass.wide) {
      _setPanel(true);
    } else {
      _openFloating();
    }
  }

  /// 有歌了或沒有歌了：面板跟著出現或收起。
  void _onHasTrack(bool hasTrack) {
    setState(() {});
    if (!hasTrack && _floating) _closeFloating();
    _panelVisible ? _dockMotion.forward() : _dockMotion.reverse();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      playbackProvider.select((state) => state != null),
      (_, hasTrack) => _onHasTrack(hasTrack),
    );
    final form = FormFactor.of(context);
    final shell = switch (form.widthClass) {
      WidthClass.narrow => _phone(context),
      WidthClass.medium => _medium(context, form.density == Density.touch),
      WidthClass.wide => _wide(context, form.density == Density.touch),
    };
    return PopScope(
      canPop: _current == Destination.home,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_current == Destination.search) {
          _leaveSearch();
        } else {
          context.go(Destination.home.path);
        }
      },
      child: CallbackShortcuts(
        bindings: {
          WindowChrome.shortcut(LogicalKeyboardKey.keyK): _focusSearch,
        },
        child: Actions(
          actions: {
            NextFocusIntent: _SkipEmptyPage<NextFocusIntent>(forward: true),
            PreviousFocusIntent: _SkipEmptyPage<PreviousFocusIntent>(
              forward: false,
            ),
            DirectionalFocusIntent: _MoveInDirection(),
          },
          child: Scaffold(
            backgroundColor: context.fmpColors.bg,
            resizeToAvoidBottomInset: false,
            body: WindowChrome.captionButtons
                ? Stack(
                    children: [
                      Positioned.fill(child: shell),
                      const Positioned(
                        top: 0,
                        right: 0,
                        child: CaptionButtons(),
                      ),
                    ],
                  )
                : shell,
          ),
        ),
      ),
    );
  }

  /// 內容區。[dragStrip] 是頂端拖動視窗的區域高；那裡只有頁面頂列的控制項
  /// 收得到點擊（[ShellTopStripGate]）。
  Widget _content(
    EdgeInsets padding,
    ShellTopBar topBar, {
    double? dragStrip,
    EdgeInsets? transport,
  }) {
    final content = ShellInsets(
      padding: padding,
      topBar: topBar,
      transport: transport,
      child: widget.child,
    );
    if (dragStrip == null || !WindowChrome.drawsTitleBar) return content;
    return ShellTopStripGate(height: dragStrip, child: content);
  }

  /// 內容區右緣就是視窗右緣時，頂列右端讓出的寬度：Windows 的視窗鈕再加 8。
  static double get _topBarInset =>
      16.0 +
      (WindowChrome.captionButtons ? WindowChrome.captionButtonsWidth - 8 : 0);

  /// 面板過場的進度 [t] 換成 [closed] 到 [open] 之間的值；減少動態效果時
  /// 版面直接到 [opened] 那一端，只有面板自己淡入淡出。
  double _panelLerp(
    double t,
    double closed,
    double open, {
    required bool opened,
  }) => FmpMotion.reduced(context)
      ? (opened ? open : closed)
      : closed + (open - closed) * t;

  /// 過場中的面板：叫出時到位才收得到點擊與焦點，收起的過場裡已經是不在
  /// 的樣子（點不到、Tab 不到、螢幕閱讀器讀不到）。
  Widget _panelMotion({
    required bool opened,
    required double t,
    required double slide,
    required bool fade,
    required Widget child,
  }) {
    final reduced = FmpMotion.reduced(context);
    return Opacity(
      key: const Key('queue-panel-motion'),
      opacity: reduced || fade ? t.clamp(0.0, 1.0) : 1,
      child: Transform.translate(
        offset: Offset(reduced ? 0 : (1 - t) * slide, 0),
        child: Inert(inert: !opened, child: child),
      ),
    );
  }

  Widget _phone(BuildContext context) {
    final media = MediaQuery.of(context);
    return GlassStage(
      background: _content(
        EdgeInsets.fromLTRB(
          20,
          media.viewPadding.top + 62,
          20,
          phoneDockHeight + 20,
        ),
        // `.ptop`：狀態列下方、高 52、左右 16。
        ShellTopBar(
          top: media.viewPadding.top,
          height: 52,
          left: 16,
          right: 16,
        ),
      ),
      child: Stack(
        children: [
          // 頁面要 dock 讓位時（搜尋多選）往下淡出，回來時反過來（小元件的
          // 出現與消失，減少動態效果時只淡入淡出）。
          Positioned.fill(
            child: AppearSwitcher(
              child: ref.watch(dockHiddenProvider)
                  ? null
                  : PhoneDock(
                      key: const ValueKey('dock'),
                      current: _current,
                      lastTab: _lastTab,
                      onTab: _select,
                      onSearch: _openSearch,
                      onLeaveSearch: _leaveSearch,
                    ),
            ),
          ),
          // 稿的 844 高框裡：有迷你播放器時離底 176，沒有時 112；安全區更高
          // 時和 dock 一起上移。
          Positioned.fill(
            child: ToastLayer(
              showQueue: _showQueue,
              bottom:
                  (_hasTrack ? 176.0 : 112.0) +
                  math.max(0.0, media.viewPadding.bottom - 34),
              stretch: true,
              touch: true,
            ),
          ),
        ],
      ),
    );
  }

  bool get _hasTrack => ref.watch(playbackProvider.select((s) => s != null));

  /// 播放膠囊（有目前曲目時）。
  List<Widget> _transport({
    required double left,
    required double right,
    required double bottom,
    required bool touch,
    required bool queueShown,
  }) => [
    Positioned(
      left: left,
      right: right,
      bottom: bottom,
      child: Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: TransportBar.maxWidth),
          child: _Transport(
            touch: touch,
            queueShown: queueShown,
            onQueue: _togglePanel,
          ),
        ),
      ),
    ),
  ];

  /// 播放膠囊上方的提示，和膠囊同樣的左右範圍、在內容欄置中；疊在最上層，
  /// 浮動面板開著時也按得到。
  Widget _transportToast({
    required double left,
    required double right,
    required double bottom,
    required bool touch,
  }) => Positioned.fill(
    // 選取列在同一個位置，它在時提示讓到上面。
    child: AnimatedPadding(
      duration: FmpMotion.mid,
      curve: FmpMotion.outCurve,
      padding: EdgeInsets.only(
        bottom: ref.watch(selectionBarShownProvider)
            ? SelectionActionBar.height + FmpSpace.s4
            : 0,
      ),
      child: ToastLayer(
        showQueue: _showQueue,
        bottom: _hasTrack
            ? bottom + TransportBar.heightOf(touch: touch) + _toastGap
            : bottom + 8,
        left: left,
        right: right,
        stretch: false,
        touch: touch,
      ),
    ),
  );

  /// 頁面伸到側欄或細欄底下多少；它們佔掉 [beside]。桌面的首頁從視窗左緣
  /// 排起，封面橫捲時從底下過，歌單頁有色的標頭也伸到底下；其他頁與觸控版面照舊從
  /// 旁邊開始。內容的內距
  /// 跟著加，頁面看到的左緣不變。
  double _underSide(double beside, bool touch) =>
      !touch && (_current == Destination.home || _playlist != null)
      ? beside
      : 0;

  Widget _medium(BuildContext context, bool touch) {
    return AnimatedBuilder(
      animation: _float,
      builder: (context, _) => _mediumFrame(context, touch, _float.value),
    );
  }

  /// 中寬度的版面，浮動面板過場到 [t]。
  Widget _mediumFrame(BuildContext context, bool touch, double t) {
    final media = MediaQuery.of(context);
    final top0 = touch ? media.viewPadding.top : 0.0;
    // 平板的細欄與浮動面板離底 20（讓出 home indicator）。
    final bottom = touch ? math.max(20.0, media.viewPadding.bottom) : 8.0;
    const side = NavRail.width + 8;
    final panelWidth = QueuePanel.floatingWidth(touch: touch);
    final opened = _floating;
    // 播放膠囊：離細欄 24（left 112），叫出面板時右端讓到面板
    // 左邊 24，跟著面板的過場。
    final transportRight = _panelLerp(
      t,
      24,
      8 + panelWidth + 24,
      opened: opened,
    );
    final panelShown = !_floatMotion.isDismissed;
    final under = _underSide(side, touch);
    // 頂端 58 是拖動視窗的區域（macOS、Windows）；包在外面，裡面的按鈕先拿到點擊。
    return WindowDragArea(
      height: top0 + 58,
      child: GlassStage(
        background: Padding(
          padding: EdgeInsets.only(left: side - under),
          child: _content(
            EdgeInsets.fromLTRB(
              under + 24,
              top0 + (touch ? 62 : 66),
              24,
              touch ? 150 : _transportInset,
            ),
            // `.wtop`：離頂 8、高 50（平板 6、52），左 24；右端讓出佇列面板鈕。
            ShellTopBar(
              top: top0 + (touch ? 6 : 8),
              height: touch ? 52 : 50,
              left: under + 24,
              right: _topBarInset,
            ),
            dragStrip: top0 + 58,
            transport: EdgeInsets.fromLTRB(
              under + 24,
              0,
              24,
              touch ? bottom : 16,
            ),
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              left: 8,
              top: top0 + 8,
              bottom: bottom,
              width: NavRail.width,
              child: NavRail(
                current: _current,
                playlist: _playlist,
                touch: touch,
                onSelect: _select,
                onCreate: _createInLibrary,
              ),
            ),
            ..._transport(
              left: side + 24,
              right: transportRight,
              bottom: touch ? bottom : 16,
              touch: touch,
              queueShown: opened,
            ),
            // 點外面關掉。
            if (opened)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _closeFloating,
                ),
              ),
            if (panelShown)
              Positioned(
                // Windows 上從視窗鈕下方開始。
                top: top0 + WindowChrome.captionButtonsHeight + 8,
                right: 8,
                bottom: bottom,
                width: panelWidth,
                // 從視窗右緣外滑進來。
                child: _panelMotion(
                  opened: opened,
                  t: t,
                  slide: panelWidth + 8,
                  fade: true,
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.escape):
                          _closeFloating,
                    },
                    child: Focus(
                      focusNode: _floatingFocus,
                      // 只為了接 Esc；整塊面板對螢幕閱讀器不是一個可聚焦的東西。
                      includeSemantics: false,
                      child: QueuePanel(touch: touch, floating: true),
                    ),
                  ),
                ),
              ),
            _transportToast(
              left: side + 24,
              right: transportRight,
              bottom: touch ? bottom : 16,
              touch: touch,
            ),
          ],
        ),
      ),
    );
  }

  /// 拖完：記住放開時實際的寬度，不是滑鼠拉到的地方。
  void _keepDraggedWidth() {
    if (_draggedWidth == null) return;
    _keepWidth(_panelWidth(_steadyWidth(context), _draggedWidth));
  }

  /// 視窗的寬，不算分級放大多出來的（`InterfaceScale.slackOf`）。
  static double _steadyWidth(BuildContext context) =>
      MediaQuery.sizeOf(context).width - InterfaceScale.slackOf(context);

  static double _panelWidth(double window, double? chosen) =>
      QueuePanel.widthIn(window, side: SideBar.width + 8, chosen: chosen);

  /// 拖完或雙擊面板的左緣：記住寬度，null 是回到預設。
  void _keepWidth(double? width) {
    setState(() => _draggedWidth = null);
    unawaited(ref.read(queuePanelWidthProvider.notifier).set(width));
  }

  Widget _wide(BuildContext context, bool touch) {
    return AnimatedBuilder(
      animation: _dock,
      builder: (context, _) => _wideFrame(context, touch, _dock.value),
    );
  }

  /// 寬級的版面，常駐面板過場到 [t]：面板寬度跟著動，內容欄與播放膠囊一起讓。
  Widget _wideFrame(BuildContext context, bool touch, double t) {
    final media = MediaQuery.of(context);
    final top0 = touch ? media.viewPadding.top : 0.0;
    final open = _panelVisible;
    final panelWidth = _panelWidth(
      _steadyWidth(context),
      _draggedWidth ?? ref.watch(queuePanelWidthProvider),
    );
    final transportBottom = touch
        ? math.max(20.0, media.viewPadding.bottom)
        : 16.0;
    // 面板佔掉的寬度：內容欄的右緣、播放膠囊右端都從這裡算。
    final taken = _panelLerp(t, 0, panelWidth, opened: open);
    // 播放膠囊：左右各離側欄與佇列面板 24（left 280、right 344）。
    final transportRight = taken + 24;
    // 側欄佔掉的寬度，與頁面伸到它底下多少。
    const beside = SideBar.width + 8;
    final under = _underSide(beside, touch);
    // 頂端 58 是拖動視窗的區域（macOS、Windows）；包在外面，裡面的按鈕先拿到點擊。
    return WindowDragArea(
      height: top0 + 58,
      child: GlassStage(
        background: Padding(
          padding: EdgeInsets.only(left: beside - under, right: taken),
          child: _content(
            EdgeInsets.fromLTRB(under + 24, top0 + 66, 24, _transportInset),
            ShellTopBar(
              top: top0 + (touch ? 6 : 8),
              height: touch ? 52 : 50,
              left: under + 24,
              right: _panelLerp(t, _topBarInset, 16, opened: open),
            ),
            dragStrip: top0 + 58,
            transport: EdgeInsets.fromLTRB(under + 24, 0, 24, transportBottom),
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              left: 8,
              top: top0 + 8,
              bottom: math.max(8.0, media.viewPadding.bottom),
              width: SideBar.width,
              child: SideBar(
                current: _current,
                playlist: _playlist,
                touch: touch,
                onSelect: _select,
                onSearch: _focusSearch,
              ),
            ),
            ..._transport(
              left: SideBar.width + 8 + 24,
              right: transportRight,
              bottom: transportBottom,
              touch: touch,
              queueShown: open,
            ),
            if (!_dockMotion.isDismissed)
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                width: panelWidth,
                // 面板跟著讓出的寬度從右緣推進來（寬度不變，內容不重排）。
                child: _panelMotion(
                  opened: open,
                  t: t,
                  slide: panelWidth,
                  fade: false,
                  child: QueuePanel(
                    touch: touch,
                    // Windows 上讓出視窗鈕那一列。
                    topInset: top0 + WindowChrome.captionButtonsHeight,
                  ),
                ),
              ),
            if (open && !touch && _dockMotion.isCompleted)
              Positioned(
                top: 0,
                bottom: 0,
                right: panelWidth - QueuePanelHandle.grip / 2,
                width: QueuePanelHandle.grip,
                child: QueuePanelHandle(
                  width: panelWidth,
                  onDrag: (width) => setState(() => _draggedWidth = width),
                  onDragEnd: _keepDraggedWidth,
                  onReset: () => _keepWidth(null),
                ),
              ),
            _transportToast(
              left: SideBar.width + 8 + 24,
              right: transportRight,
              bottom: transportBottom,
              touch: touch,
            ),
          ],
        ),
      ),
    );
  }
}

/// 有目前曲目時的播放膠囊；位置與進度一起變，只有它跟著播放狀態重畫。
class _Transport extends ConsumerWidget {
  const _Transport({
    required this.touch,
    required this.queueShown,
    required this.onQueue,
  });

  final bool touch;
  final bool queueShown;
  final VoidCallback onQueue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 秒數變了才重建；進度條自己照像素走。
    ref.watch(
      playbackProvider.select(
        (s) => s == null
            ? null
            : (s.track, s.status, s.effectiveDuration, s.position.inSeconds),
      ),
    );
    final state = ref.read(playbackProvider);
    // 出現與消失比照手機的迷你播放器（`DESIGN.md`〈狀態變化對照〉的小元件）。
    return AppearSwitcher(
      child: state == null
          ? null
          : TransportBar(
              key: const ValueKey('transport'),
              state: state,
              touch: touch,
              queueShown: queueShown,
              onQueue: onQueue,
            ),
    );
  }
}

/// Tab 不停在沒有可聚焦東西的頁面（例如空狀態、還沒搜過的搜尋頁）：頁面在
/// 外殼裡自己的路由，那個焦點範圍是空的時，框架的 Tab 會停在它上面（看不到
/// 外框），從它再按也一直把焦點還給它自己，走不到外殼的導覽與播放控制。這裡
/// 照框架預設（`NextFocusAction`）走一格，落在空的頁面就在外殼那一層再走一
/// 格。一律接手：Actions 找到最近的動作就停，停用的動作不會讓給上層的預設，
/// Tab 會整個失效。
class _SkipEmptyPage<T extends Intent> extends Action<T> {
  _SkipEmptyPage({required this.forward});

  final bool forward;

  static FocusScopeNode? get _emptyPage {
    final focus = FocusManager.instance.primaryFocus;
    return focus is FocusScopeNode &&
            focus.enclosingScope != null &&
            focus.traversalDescendants.isEmpty
        ? focus
        : null;
  }

  bool _step(FocusNode from) =>
      forward ? from.nextFocus() : from.previousFocus();

  @override
  Object? invoke(T intent) {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null) return false;
    final moved = _step(_emptyPage?.enclosingScope ?? focus);
    // 焦點在 microtask 裡才換過去；換完落在空的頁面上就再走一格。
    scheduleMicrotask(() {
      if (_emptyPage case final page?) _step(page.enclosingScope!);
      scheduleMicrotask(FocusMovedNotification.dispatchFromFocus);
    });
    return moved;
  }
}

/// 方向鍵照框架預設移動焦點，另外告訴頁面。
///
/// 這裡和 [_SkipEmptyPage] 發 [FocusMovedNotification]，不靠
/// `FocusTraversalPolicy.requestFocusCallback`：Tab 走完一圈繞回來時，框架用
/// 的是 App 外面（`View`）的 policy，換不掉。
class _MoveInDirection extends DirectionalFocusAction {
  @override
  void invoke(DirectionalFocusIntent intent) {
    super.invoke(intent);
    scheduleMicrotask(FocusMovedNotification.dispatchFromFocus);
  }
}
