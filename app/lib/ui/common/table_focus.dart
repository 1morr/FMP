import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 桌面表格（佇列、搜尋結果）的鍵盤焦點：整張表是一個 Tab 停點，選取的那列
/// 就是焦點所在（同系統的清單）：↑／↓ 移動選取，焦點外框畫在選取的列外面，
/// Shift+F10 或選單鍵打開那列的選單（Windows 與多數桌面 App 的慣例）。

/// 開選單的鍵：選單鍵，或 Shift+F10。
bool isMenuKey(KeyEvent event) =>
    event.logicalKey == LogicalKeyboardKey.contextMenu ||
    (event.logicalKey == LogicalKeyboardKey.f10 &&
        HardwareKeyboard.instance.isShiftPressed);

/// [node] 有焦點、而且最後一下輸入是鍵盤（`:focus-visible` 的語意）時為真：
/// 按下滑鼠或手指就不算，即使焦點是點出來的。框架的 highlight mode 在滑鼠
/// 之後仍是 traditional，所以自己看最後一下輸入。
class KeyboardFocus extends ValueNotifier<bool> {
  KeyboardFocus(this.node) : super(false) {
    node.addListener(_update);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  final FocusNode node;
  bool _lastInputWasKey = false;

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent && _lastInputWasKey) {
      _lastInputWasKey = false;
      _update();
    }
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent && !_lastInputWasKey) {
      _lastInputWasKey = true;
      _update();
    }
    return false;
  }

  void _update() => value = node.hasPrimaryFocus && _lastInputWasKey;

  @override
  void dispose() {
    node.removeListener(_update);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }
}

/// 表格的一列在 [focused] 時畫焦點外框，剛變成焦點時捲進看得到的地方；
/// 選取的列帶著 [anchor]，鍵盤開選單時從它的左下角長出來。
class FocusableTableRow extends StatefulWidget {
  const FocusableTableRow({
    super.key,
    required this.focused,
    required this.radius,
    required this.child,
    required this.onActivate,
    this.anchor,
  });

  final bool focused;

  /// 螢幕閱讀器點這列（雙擊或 ↩ 的同一件事，例如播放）。列自己不是一個
  /// Tab 停點，但對螢幕閱讀器是表格裡可聚焦的一項，[focused] 時是焦點。
  final VoidCallback onActivate;
  final double radius;
  final RowMenuAnchor? anchor;
  final Widget child;

  @override
  State<FocusableTableRow> createState() => _FocusableTableRowState();
}

class _FocusableTableRowState extends State<FocusableTableRow> {
  @override
  void didUpdateWidget(FocusableTableRow old) {
    super.didUpdateWidget(old);
    if (old.anchor?._row == context) old.anchor!._row = null;
    if (widget.focused && !old.focused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) revealInPage(context);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    widget.anchor?._row = context;
    return Semantics(
      focusable: true,
      focused: widget.focused,
      onTap: widget.onActivate,
      child: FocusRing(
        visible: widget.focused,
        radius: widget.radius,
        child: widget.child,
      ),
    );
  }
}

/// 鍵盤開選單的位置：帶著它的那一列（[FocusableTableRow.anchor]）的左下角。
/// 不用 GlobalKey：視窗跨過寬度分級時，它會在排版途中從舊的列搬到新的列，
/// 輔助功能開著時框架的斷言就一直跳。
class RowMenuAnchor {
  BuildContext? _row;

  /// 螢幕座標；那一列不在畫面上時是 null。
  Offset? get position {
    final row = _row;
    if (row == null || !row.mounted) return null;
    final box = row.findRenderObject()! as RenderBox;
    return box.localToGlobal(box.size.bottomLeft(Offset.zero));
  }
}
