import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/hairline.dart';
import 'package:material_ui/material_ui.dart';

/// 選單的一列或一條分隔線。
sealed class GlassMenuEntry<T> {
  const GlassMenuEntry();
}

/// 選單的一個項目（`.gmenu .mi`）。
class GlassMenuItem<T> extends GlassMenuEntry<T> {
  const GlassMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.shortcut,
    this.destructive = false,
    this.enabled = true,
    this.checked,
    this.detail,
    this.submenu,
  });

  final T value;

  /// 旁邊再展開的一塊（[GlassSubmenu]）：滑鼠停一下、按 → 或點它就打開。裡面的東西
  /// 自己做事、自己收掉選單，選單不會回傳 [value]。
  final GlassSubmenu? submenu;

  /// 標題下面一行灰字，說明這個選項實際是什麼（例如「玻璃效果」的三級）。
  final String? detail;

  /// 單選清單（例如排序）的一項：true 在圖示的位置畫勾，false 留同樣的空位
  /// 讓字對齊；null 是一般項目，照 [icon]。
  final bool? checked;
  final String label;
  final FmpIcons? icon;

  /// 桌面列尾的鍵盤提示（`.k`）。
  final String? shortcut;

  /// 會刪掉東西的動作：圖示是 `--danger`。字照常，紅字壓在很亮或很暗的封面上
  /// 讀不清楚。
  final bool destructive;

  /// 停用時 40% 透明、點不了。
  final bool enabled;
}

/// 選單項目展開的那一塊：多寬，與裡面的內容。
class GlassSubmenu {
  const GlassSubmenu({required this.width, required this.builder});

  final double width;
  final WidgetBuilder builder;
}

/// [context] 那一塊在螢幕上的位置。
Rect globalRectOf(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// 分隔線（`.ms`）；[thick] 是區隔會動到資料的動作的粗分隔（`.ms.thick`）。
class GlassMenuDivider<T> extends GlassMenuEntry<T> {
  const GlassMenuDivider({this.thick = false});

  final bool thick;
}

/// 選單的寬：觸控 252、滑鼠 236。要讓選單右緣對齊某個東西時用。
double glassMenuWidth({required bool touch}) => touch ? 252 : 236;

/// 在 [at]（全域座標）打開玻璃選單（`.gmenu`，`docs/design/DESIGN.md`
/// 〈選單〉）：厚玻璃、跟主題走；觸控與滑鼠兩種密度照 `platform/` 的密度。
/// 選了回傳那個項目的值，點外面或按 Esc 回傳 null。方向鍵移動、↩ 選取。用鍵盤
/// 打開時先亮一項；用滑鼠或手指打開時什麼都不亮（和 macOS 原生的選單一樣）。
/// 從 [origin] 長出來、縮回去（全域座標，不給就是 [at]）；減少動態效果時直接
/// 出現與消失。
/// [header] 是頂端的摘要（`.mh`：動作作用在哪首曲目），下面接一條細分隔。
Future<T?> showGlassMenu<T>({
  required BuildContext context,
  required Offset at,
  Offset? origin,
  required List<GlassMenuEntry<T>> entries,
  Widget? header,
}) {
  final touch = FormFactor.of(context).density == Density.touch;
  final byKeyboard = _openingKeyPressed();
  final reduced = FmpMotion.reduced(context);
  return Navigator.of(context, rootNavigator: true).push(
    PreservedDialogRoute<T>(
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: const Color(0x00000000),
      transitionDuration: reduced ? Duration.zero : FmpMotion.menuOpen,
      closeDuration: reduced ? Duration.zero : FmpMotion.menuClose,
      transitionBuilder: (context, animation, _, child) =>
          _Grow(animation: animation, origin: origin ?? at, child: child),
      pageBuilder: (context, _, _) => _MenuPage<T>(
        at: at,
        entries: entries,
        touch: touch,
        header: header,
        byKeyboard: byKeyboard,
      ),
    ),
  );
}

/// 不在選單裡、自己從 [from]（全域座標）上面長出來的一塊，例如動作列的「加入歌單」。
/// 內容自己收掉它。
Future<void> showGlassPanel(
  BuildContext context, {
  required Rect from,
  required GlassSubmenu panel,
}) {
  final reduced = FmpMotion.reduced(context);
  return Navigator.of(context, rootNavigator: true).push(
    PreservedDialogRoute<void>(
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: const Color(0x00000000),
      transitionDuration: reduced ? Duration.zero : FmpMotion.panelOpen,
      closeDuration: reduced ? Duration.zero : FmpMotion.menuClose,
      transitionBuilder: (context, animation, _, child) =>
          _Grow(animation: animation, origin: from.topCenter, child: child),
      pageBuilder: (context, _, _) => CustomSingleChildLayout(
        delegate: _PanelPosition.above(from),
        child: _CloseOnResize(
          child: FocusScope(autofocus: true, child: _Panel(panel: panel)),
        ),
      ),
    ),
  );
}

/// 選單，與它旁邊展開的那一塊（[GlassMenuItem.submenu]）。
///
/// 滑鼠停在那一項上  120 毫秒 才展開。離開它  260 毫秒 才收；這段時間裡滑鼠
/// 往展開的那一塊移（留在滑鼠和它近的那一邊圍成的三角形裡）就重新算，斜著移過去經過
/// 別的項目也不會中途關掉。正在裡面打字時不收。
class _MenuPage<T> extends StatefulWidget {
  const _MenuPage({
    required this.at,
    required this.entries,
    required this.touch,
    required this.byKeyboard,
    this.header,
  });

  final Offset at;
  final List<GlassMenuEntry<T>> entries;
  final bool touch;
  final bool byKeyboard;
  final Widget? header;

  @override
  State<_MenuPage<T>> createState() => _MenuPageState<T>();
}

class _MenuPageState<T> extends State<_MenuPage<T>> {
  static const _openAfter = Duration(milliseconds: 120);
  static const _closeAfter = Duration(milliseconds: 260);

  final _panel = GlobalKey();
  final _inside = FocusScopeNode(debugLabel: 'glass submenu');

  /// 展開的是第幾項、那一項在哪裡。
  int? _open;
  Rect _from = Rect.zero;
  FocusNode? _item;

  Timer? _opening;
  Timer? _closing;
  Offset? _pointer;

  @override
  void dispose() {
    _opening?.cancel();
    _closing?.cancel();
    _inside.dispose();
    super.dispose();
  }

  bool get _typing =>
      _inside.hasFocus &&
      FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<EditableText>() !=
          null;

  void _show(
    int index,
    BuildContext item,
    FocusNode node, {
    bool enter = false,
  }) {
    _opening?.cancel();
    _closing?.cancel();
    if (_open != index) {
      setState(() {
        _open = index;
        _from = globalRectOf(item);
        _item = node;
      });
    }
    if (enter) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _open == index) {
          _inside.requestFocus();
          _inside.nextFocus();
        }
      });
    }
  }

  void _hide({bool focusItem = false}) {
    _opening?.cancel();
    _closing?.cancel();
    if (_open == null) return;
    if (focusItem || _inside.hasFocus) _item?.requestFocus();
    setState(() => _open = null);
  }

  /// 滑鼠移到第 [index] 項上。
  void _onHover(int index, BuildContext item, FocusNode node) {
    _opening?.cancel();
    final entry = widget.entries[index];
    if (entry is GlassMenuItem<T> && entry.submenu != null) {
      _closing?.cancel();
      if (_open != index) {
        _opening = Timer(_openAfter, () {
          if (mounted && item.mounted) _show(index, item, node);
        });
      }
    } else if (_open != null) {
      _closeSoon();
    }
  }

  void _closeSoon() {
    _closing?.cancel();
    _closing = Timer(_closeAfter, () {
      if (mounted && !_typing) _hide();
    });
  }

  void _onPointer(PointerHoverEvent event) {
    final before = _pointer;
    _pointer = event.position;
    if (before == null || !(_closing?.isActive ?? false)) return;
    final panel = _panel.currentContext;
    if (panel != null &&
        headsFor(globalRectOf(panel), from: before, to: event.position)) {
      _closeSoon();
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = switch (_open) {
      final index? => widget.entries[index] as GlassMenuItem<T>,
      null => null,
    };
    return MouseRegion(
      opaque: false,
      onHover: _onPointer,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomSingleChildLayout(
            delegate: _MenuPosition(widget.at),
            child: _CloseOnResize(
              child: _GlassMenu<T>(
                entries: widget.entries,
                touch: widget.touch,
                header: widget.header,
                byKeyboard: widget.byKeyboard,
                open: _open,
                onHover: _onHover,
                onOpen: (index, item, node) =>
                    _show(index, item, node, enter: true),
                mayTakeFocus: () => !_typing,
              ),
            ),
          ),
          if (open?.submenu case final submenu?)
            _GrowOnce(
              key: ValueKey(_open),
              from: _from,
              width: submenu.width,
              child: CustomSingleChildLayout(
                delegate: _PanelPosition.beside(_from),
                child: MouseRegion(
                  onEnter: (_) => _closing?.cancel(),
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
                        if (!_typing) _hide(focusItem: true);
                      },
                    },
                    child: FocusScope(
                      node: _inside,
                      child: KeyedSubtree(
                        key: _panel,
                        child: _Panel(panel: submenu),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 滑鼠從 [from] 移到 [to] 是往 [panel] 去：還在 [from] 和 [panel] 近的那一邊圍成的
/// 三角形裡。上下各放寬一點，手不穩也算。
bool headsFor(Rect panel, {required Offset from, required Offset to}) {
  const slack = 8.0;
  final right = panel.center.dx > from.dx;
  final near = right ? panel.left : panel.right;
  final whole = near - from.dx;
  final gone = to.dx - from.dx;
  // 沒有往那一邊動。
  if (whole == 0 || gone == 0 || gone.sign != whole.sign) return false;
  final part = math.min(1, gone / whole);
  final top = from.dy + (panel.top - slack - from.dy) * part;
  final bottom = from.dy + (panel.bottom + slack - from.dy) * part;
  return to.dy >= top && to.dy <= bottom;
}

/// 展開的那一塊玻璃。
class _Panel extends StatelessWidget {
  const _Panel({required this.panel});

  final GlassSubmenu panel;

  static const maxHeight = 440.0;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: panel.width, maxHeight: maxHeight),
    child: Glass(
      variant: GlassVariant.thick,
      radius: 16,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Semantics(
            explicitChildNodes: true,
            child: panel.builder(context),
          ),
        ),
      ),
    ),
  );
}

/// 展開時從那一項的旁邊長出來一次。
class _GrowOnce extends StatefulWidget {
  const _GrowOnce({
    super.key,
    required this.from,
    required this.width,
    required this.child,
  });

  final Rect from;
  final double width;
  final Widget child;

  @override
  State<_GrowOnce> createState() => _GrowOnceState();
}

class _GrowOnceState extends State<_GrowOnce>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: FmpMotion.panelOpen,
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    FmpMotion.reduced(context) ? _controller.value = 1 : _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Grow(
    animation: _controller,
    origin:
        _PanelPosition.opensRight(
          widget.from,
          widget.width,
          MediaQuery.sizeOf(context).width,
        )
        ? widget.from.centerRight
        : widget.from.centerLeft,
    child: widget.child,
  );
}

/// 展開的那一塊放在 [from] 的右邊，放不下就左邊；或放在它上面。離視窗邊緣至少 8。
class _PanelPosition extends SingleChildLayoutDelegate {
  const _PanelPosition.beside(this.from) : _above = false;
  const _PanelPosition.above(this.from) : _above = true;

  final Rect from;
  final bool _above;

  static const _margin = 8.0;

  /// 和那一項之間：剛好在選單的框外面。
  static const _gap = 8.0;

  static bool opensRight(Rect from, double width, double window) =>
      from.right + _gap + width <= window - _margin ||
      // 兩邊都放不下時留在右邊。
      from.left - _gap - width < _margin;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen().deflate(const EdgeInsets.all(_margin));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final double x;
    final double y;
    if (_above) {
      x = from.center.dx - child.width / 2;
      y = from.top - 12 - child.height;
    } else {
      x = opensRight(from, child.width, size.width)
          ? from.right + _gap
          : from.left - _gap - child.width;
      y = from.top - 6;
    }
    return Offset(
      x.clamp(_margin, math.max(_margin, size.width - child.width - _margin)),
      y.clamp(_margin, math.max(_margin, size.height - child.height - _margin)),
    );
  }

  @override
  bool shouldRelayout(_PanelPosition old) =>
      old.from != from || old._above != _above;
}

/// 選單的過場：以 [origin] 為原點放大到原本的大小，關的時候縮回去。[child] 鋪滿
/// 整個視窗，所以 [origin] 就是它的座標。
class _Grow extends StatefulWidget {
  const _Grow({
    required this.animation,
    required this.origin,
    required this.child,
  });

  final Animation<double> animation;
  final Offset origin;
  final Widget child;

  @override
  State<_Grow> createState() => _GrowState();
}

class _GrowState extends State<_Grow> {
  /// 剛出現時的大小（比例）。
  static const _from = .2;

  // 開到一半就關時，[CurvedAnimation] 沿著原本的曲線退回去，不會跳。
  late final _size = CurvedAnimation(
    parent: widget.animation,
    curve: FmpMotion.springCurve,
    reverseCurve: FmpMotion.morphCurve.flipped,
  );
  late final _fade = CurvedAnimation(
    parent: widget.animation,
    curve: const Interval(0, .3),
    reverseCurve: const Interval(0, .7),
  );

  @override
  void dispose() {
    _size.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GlassFade(
    opacity: _fade,
    child: AnimatedBuilder(
      animation: _size,
      builder: (context, child) => Transform.scale(
        key: const Key('menu-grow'),
        scale: _from + (1 - _from) * _size.value,
        alignment: Alignment.topLeft,
        origin: widget.origin,
        child: child,
      ),
      child: widget.child,
    ),
  );
}

/// 打開選單的那一下是不是按鍵：這時還有鍵按著。⌘、⌃ 這類修飾鍵不算，按著它們
/// 點滑鼠也會打開選單。
bool _openingKeyPressed() {
  final keys = HardwareKeyboard.instance;
  return keys.logicalKeysPressed.any((key) => !_modifiers.contains(key));
}

final _modifiers = {
  for (final key in [
    LogicalKeyboardKey.shift,
    LogicalKeyboardKey.control,
    LogicalKeyboardKey.alt,
    LogicalKeyboardKey.meta,
  ])
    ...LogicalKeyboardKey.expandSynonyms({key}),
  LogicalKeyboardKey.capsLock,
  LogicalKeyboardKey.fn,
};

/// 視窗大小一變就關掉選單，什麼都不選（和 macOS 原生的選單一樣）：選單照打開
/// 那一刻的位置放，底下的列移走之後就對不上了。
class _CloseOnResize extends StatefulWidget {
  const _CloseOnResize({required this.child});

  final Widget child;

  @override
  State<_CloseOnResize> createState() => _CloseOnResizeState();
}

class _CloseOnResizeState extends State<_CloseOnResize> {
  Size? _opened;
  bool _closing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    _opened ??= size;
    if (size == _opened || _closing) return;
    _closing = true;
    final route = ModalRoute.of(context)!;
    // 正在排版，不能當場換路由。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator!.removeRoute(route);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 選單左上角放在 [at]，超出畫面時往左、往上翻，離邊緣至少 8。
class _MenuPosition extends SingleChildLayoutDelegate {
  _MenuPosition(this.at);

  final Offset at;
  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = at.dx;
    var y = at.dy;
    if (x + child.width > size.width - _margin) x = at.dx - child.width;
    if (y + child.height > size.height - _margin) y = at.dy - child.height;
    return Offset(
      x.clamp(_margin, math.max(_margin, size.width - child.width - _margin)),
      y.clamp(_margin, math.max(_margin, size.height - child.height - _margin)),
    );
  }

  @override
  bool shouldRelayout(_MenuPosition old) => old.at != at;
}

class _GlassMenu<T> extends StatefulWidget {
  const _GlassMenu({
    required this.entries,
    required this.touch,
    required this.byKeyboard,
    required this.open,
    required this.onHover,
    required this.onOpen,
    required this.mayTakeFocus,
    this.header,
  });

  final List<GlassMenuEntry<T>> entries;
  final bool touch;
  final bool byKeyboard;
  final Widget? header;

  /// 展開的是第幾項；沒有是 null。
  final int? open;

  /// 滑鼠移到第幾項上，與要展開第幾項。
  final void Function(int index, BuildContext item, FocusNode node) onHover;
  final void Function(int index, BuildContext item, FocusNode node) onOpen;

  /// 滑鼠移上去能不能把焦點帶過來；正在展開的那一塊裡打字時不行。
  final bool Function() mayTakeFocus;

  @override
  State<_GlassMenu<T>> createState() => _GlassMenuState<T>();
}

class _GlassMenuState<T> extends State<_GlassMenu<T>> {
  /// 選單本身的焦點：沒有一項亮著時停在這裡，Esc 與方向鍵才進得來。
  final _menu = FocusNode(debugLabel: 'glass menu', skipTraversal: true);
  late final _items = [for (final _ in widget.entries) FocusNode()];

  /// 鍵盤從哪一項開始：單選清單是目前選到的那項，其他是第一個可選的。
  late final int _start = () {
    bool usable(GlassMenuEntry<T> e) => e is GlassMenuItem<T> && e.enabled;
    final chosen = widget.entries.indexWhere(
      (e) => usable(e) && (e as GlassMenuItem<T>).checked == true,
    );
    return chosen >= 0 ? chosen : widget.entries.indexWhere(usable);
  }();

  static final _entering = {
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.tab,
  };

  @override
  void dispose() {
    _menu.dispose();
    for (final node in _items) {
      node.dispose();
    }
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!node.hasPrimaryFocus ||
        event is! KeyDownEvent ||
        _start < 0 ||
        !_entering.contains(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    _items[_start].requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final _GlassMenu(:entries, :touch, :header, :byKeyboard) = widget;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      child: SizedBox(
        width: glassMenuWidth(touch: touch),
        child: Glass(
          variant: GlassVariant.thick,
          radius: touch ? 22 : 14,
          // 對話框路由裡沒有 Material：補上預設字型樣式，字才不帶除錯底線。
          child: Material(
            type: MaterialType.transparency,
            child: Padding(
              padding: touch
                  ? const EdgeInsets.symmetric(vertical: 6)
                  : const EdgeInsets.all(5),
              child: Focus(
                focusNode: _menu,
                autofocus: !byKeyboard || _start < 0,
                includeSemantics: false,
                onKeyEvent: _onKey,
                child: FocusTraversalGroup(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (header case final header?) ...[
                        Padding(
                          padding: touch
                              ? const EdgeInsets.fromLTRB(14, 6, 14, 10)
                              : const EdgeInsets.fromLTRB(8, 5, 8, 8),
                          child: header,
                        ),
                        Padding(
                          padding: EdgeInsets.only(
                            bottom: touch ? 5 : 4,
                            left: touch ? 0 : 8,
                            right: touch ? 0 : 8,
                          ),
                          child: Hairline(
                            color: colors.glassInk.withValues(alpha: 0.14),
                          ),
                        ),
                      ],
                      for (final (i, entry) in entries.indexed)
                        switch (entry) {
                          GlassMenuItem<T>() => _Item<T>(
                            item: entry,
                            touch: touch,
                            focusNode: _items[i],
                            onLeave: _menu.requestFocus,
                            autofocus: byKeyboard && i == _start,
                            open: widget.open == i,
                            onHover: (item) =>
                                widget.onHover(i, item, _items[i]),
                            onOpen: (item) => widget.onOpen(i, item, _items[i]),
                            mayTakeFocus: widget.mayTakeFocus,
                          ),
                          GlassMenuDivider<T>(thick: true) => Container(
                            height: 7,
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            color: colors.glassInk.withValues(alpha: 0.06),
                          ),
                          GlassMenuDivider<T>() => Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: touch ? 5 : 4,
                              horizontal: touch ? 0 : 8,
                            ),
                            child: Hairline(
                              color: colors.glassInk.withValues(alpha: 0.14),
                            ),
                          ),
                        },
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Item<T> extends StatefulWidget {
  const _Item({
    required this.item,
    required this.touch,
    required this.focusNode,
    required this.onLeave,
    required this.autofocus,
    required this.open,
    required this.onHover,
    required this.onOpen,
    required this.mayTakeFocus,
  });

  final GlassMenuItem<T> item;
  final bool touch;
  final FocusNode focusNode;

  /// 滑鼠離開有焦點的這一項：把焦點還給選單。
  final VoidCallback onLeave;
  final bool autofocus;

  /// 旁邊展開著它的那一塊。
  final bool open;
  final ValueChanged<BuildContext> onHover;
  final ValueChanged<BuildContext> onOpen;
  final bool Function() mayTakeFocus;

  @override
  State<_Item<T>> createState() => _ItemState<T>();
}

class _ItemState<T> extends State<_Item<T>> {
  bool _highlighted = false;

  /// 亮的只有一項，就是有焦點的那項：滑鼠移上去焦點跟著來，移開就放掉，
  /// 不會亮兩項，也不會按 ↩ 選到沒亮的。
  void _hover(bool over) {
    if (over) widget.onHover(context);
    if (!widget.mayTakeFocus()) return;
    setState(() => _highlighted = over);
    if (over) {
      widget.focusNode.requestFocus();
    } else if (widget.focusNode.hasFocus) {
      widget.onLeave();
    }
  }

  /// 連點時第二下已經在關了：再關一次會把底下的頁面也關掉。
  void _choose() {
    if (widget.item.submenu != null) return widget.onOpen(context);
    if (ModalRoute.isCurrentOf(context) ?? false) {
      Navigator.of(context).pop(widget.item.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final touch = widget.touch;
    final colors = context.fmpColors;
    final lit = (_highlighted || widget.open) && item.enabled;
    // 亮起來的底比較淺，次要的字跟著用主要的字色才讀得清楚。
    final ink2 = lit ? colors.glassInk : colors.glassInk2;
    final iconSize = touch ? 20.0 : 15.0;
    final glyph = switch (item.checked) {
      true => FmpIcons.check,
      false => null,
      null => item.icon,
    };
    final icon = glyph == null
        ? (item.checked == false ? SizedBox(width: iconSize) : null)
        : FmpIcon(
            glyph,
            size: iconSize,
            color: item.destructive ? colors.danger : ink2,
          );
    final title = Text(
      item.label,
      style: context.fmpText.body.copyWith(
        fontSize: touch ? 16 : 13,
        height: touch ? 21 / 16 : 17 / 13,
        letterSpacing: 0,
        color: colors.glassInk,
      ),
    );
    final label = Expanded(
      child: switch (item.detail) {
        null => title,
        final detail => Padding(
          padding: EdgeInsets.symmetric(vertical: touch ? 6 : 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              title,
              Text(
                detail,
                style: TextStyle(
                  fontSize: touch ? 13 : 11.5,
                  height: touch ? 17 / 13 : 15 / 11.5,
                  letterSpacing: 0,
                  color: ink2,
                ),
              ),
            ],
          ),
        ),
      },
    );
    final row = Row(
      children: [
        if (!touch && icon != null) ...[icon, const SizedBox(width: 9)],
        label,
        if (item.shortcut case final shortcut? when !touch)
          Text(
            shortcut,
            style: context.fmpText.cap
                .copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0,
                  color: ink2,
                )
                .tabular,
          ),
        if (touch && icon != null) ...[const SizedBox(width: 12), icon],
        if (item.submenu != null && !touch)
          FmpIcon(FmpIcons.chevR, size: 14, color: ink2),
      ],
    );
    return Opacity(
      opacity: item.enabled ? 1 : 0.4,
      child: CallbackShortcuts(
        bindings: {
          if (item.submenu != null)
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                widget.onOpen(context),
        },
        child: FocusableActionDetector(
          enabled: item.enabled,
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          mouseCursor: item.enabled
              ? SystemMouseCursors.click
              : MouseCursor.defer,
          onShowHoverHighlight: _hover,
          onShowFocusHighlight: (value) => setState(() => _highlighted = value),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                _choose();
                return null;
              },
            ),
          },
          child: Semantics(
            button: true,
            enabled: item.enabled,
            expanded: item.submenu == null ? null : widget.open,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: item.enabled ? _choose : null,
              // 亮起來的那塊是半透明的，玻璃與底下的顏色照樣透得出來。
              child: PreservedTweenBuilder(
                value: lit ? 1.0 : 0.0,
                duration: FmpMotion.fast,
                lerp: (a, b, t) => a + (b - a) * t,
                builder: (context, shown, child) => Container(
                  constraints: BoxConstraints(minHeight: touch ? 44 : 28),
                  // 觸控的選單上下留 6、圓角 22：亮起來的那塊左右也留 6，圓角同心。
                  margin: EdgeInsets.symmetric(horizontal: touch ? 6 : 0),
                  padding: EdgeInsets.symmetric(horizontal: touch ? 10 : 9),
                  decoration: BoxDecoration(
                    color: shown == 0
                        ? null
                        : colors.glassPress.withValues(
                            alpha: colors.glassPress.a * shown,
                          ),
                    borderRadius: BorderRadius.circular(touch ? 16 : 8),
                  ),
                  alignment: Alignment.centerLeft,
                  child: child,
                ),
                child: row,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
