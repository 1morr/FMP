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
  });

  final T value;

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
      pageBuilder: (context, _, _) => CustomSingleChildLayout(
        delegate: _MenuPosition(at),
        child: _CloseOnResize(
          child: _GlassMenu<T>(
            entries: entries,
            touch: touch,
            header: header,
            byKeyboard: byKeyboard,
          ),
        ),
      ),
    ),
  );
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
    this.header,
  });

  final List<GlassMenuEntry<T>> entries;
  final bool touch;
  final bool byKeyboard;
  final Widget? header;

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
  });

  final GlassMenuItem<T> item;
  final bool touch;
  final FocusNode focusNode;

  /// 滑鼠離開有焦點的這一項：把焦點還給選單。
  final VoidCallback onLeave;
  final bool autofocus;

  @override
  State<_Item<T>> createState() => _ItemState<T>();
}

class _ItemState<T> extends State<_Item<T>> {
  bool _highlighted = false;

  /// 亮的只有一項，就是有焦點的那項：滑鼠移上去焦點跟著來，移開就放掉，
  /// 不會亮兩項，也不會按 ↩ 選到沒亮的。
  void _hover(bool over) {
    setState(() => _highlighted = over);
    if (over) {
      widget.focusNode.requestFocus();
    } else if (widget.focusNode.hasFocus) {
      widget.onLeave();
    }
  }

  /// 連點時第二下已經在關了：再關一次會把底下的頁面也關掉。
  void _choose() {
    if (ModalRoute.isCurrentOf(context) ?? false) {
      Navigator.of(context).pop(widget.item.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final touch = widget.touch;
    final colors = context.fmpColors;
    final lit = _highlighted && item.enabled;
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
      ],
    );
    return Opacity(
      opacity: item.enabled ? 1 : 0.4,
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
    );
  }
}
