import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderSliver;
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
/// 之後仍是 traditional，所以自己看最後一下輸入。單獨按修飾鍵（按住 ⌘ 準備點
/// 選）不算輸入。
///
/// [onEnter] 是使用者用鍵盤把焦點移到了 [node]（Tab、⇧Tab、方向鍵）。關掉選單、
/// 切回 App、收起播放頁時框架把焦點還回來不算，之後又按了別的鍵也不算。
class KeyboardFocus extends ValueNotifier<bool> {
  KeyboardFocus(this.node, {this.onEnter}) : super(false) {
    node.addListener(_onFocus);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    _app;
    _had;
  }

  final FocusNode node;
  final VoidCallback? onEnter;
  bool _lastInputWasKey = false;

  /// 最後一下輸入是移動焦點的鍵。
  bool _moving = false;
  late bool _had = node.hasPrimaryFocus;

  /// 離開 App 以前按的不算：回來時焦點是框架還的。
  late final _app = AppLifecycleListener(onInactive: () => _moving = false);

  static final _modifiers = {
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.capsLock,
    LogicalKeyboardKey.fn,
  };

  static bool _movesFocus(KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (keys.isMetaPressed || keys.isControlPressed || keys.isAltPressed) {
      return false;
    }
    return switch (event.logicalKey) {
      LogicalKeyboardKey.tab => true,
      LogicalKeyboardKey.arrowUp ||
      LogicalKeyboardKey.arrowDown ||
      LogicalKeyboardKey.arrowLeft ||
      LogicalKeyboardKey.arrowRight => !keys.isShiftPressed,
      _ => false,
    };
  }

  void _onPointer(PointerEvent event) {
    if (event is! PointerDownEvent) return;
    _moving = false;
    if (_lastInputWasKey) {
      _lastInputWasKey = false;
      _update();
    }
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyUpEvent || _modifiers.contains(event.logicalKey)) {
      return false;
    }
    _moving = _movesFocus(event);
    if (!_lastInputWasKey) {
      _lastInputWasKey = true;
      _update();
    }
    return false;
  }

  void _onFocus() {
    final has = node.hasPrimaryFocus;
    final entered = has && !_had && _moving;
    _had = has;
    if (entered) onEnter?.call();
    _update();
  }

  void _update() => value = node.hasPrimaryFocus && _lastInputWasKey;

  @override
  void dispose() {
    node.removeListener(_onFocus);
    _app.dispose();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }
}

/// 表格的鍵盤焦點停在 [node]：[onKeyEvent] 接表格的按鍵，Tab 走進來時把
/// 選取的列捲出來。對螢幕閱讀器，可聚焦的是一列一列（[FocusableTableRow]），
/// 不是整張表。
class TableFocus extends StatelessWidget {
  const TableFocus({
    super.key,
    required this.node,
    required this.selectedRow,
    required this.isEmpty,
    required this.onKeyEvent,
    required this.child,
  });

  final FocusNode node;
  final SelectedRow selectedRow;

  /// 沒有列可畫外框，不是 Tab 停點。
  final bool isEmpty;
  final FocusOnKeyEventCallback onKeyEvent;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<FocusMovedNotification>(
        onNotification: (moved) {
          if (moved.target != node.context) return false;
          unawaited(selectedRow.reveal());
          return true;
        },
        child: Focus(
          focusNode: node,
          onKeyEvent: onKeyEvent,
          includeSemantics: false,
          skipTraversal: isEmpty,
          child: child,
        ),
      );
}

/// 表格的一列，在 [focused] 時畫焦點外框。選取的那列帶著 [selectedRow]。
class FocusableTableRow extends StatefulWidget {
  const FocusableTableRow({
    super.key,
    required this.focused,
    required this.radius,
    required this.child,
    required this.onActivate,
    this.selectedRow,
    this.inset = false,
  });

  final bool focused;

  /// 螢幕閱讀器點這列（雙擊或 ↩ 的同一件事，例如播放）。列自己不是一個
  /// Tab 停點，但對螢幕閱讀器是表格裡可聚焦的一項，[focused] 時是焦點。
  final VoidCallback onActivate;
  final double radius;
  final SelectedRow? selectedRow;

  /// 外框畫在列裡面（[FocusRing.inset]）：列和清單一樣寬時，畫在外面會被清單裁掉。
  final bool inset;
  final Widget child;

  @override
  State<FocusableTableRow> createState() => _FocusableTableRowState();
}

class _FocusableTableRowState extends State<FocusableTableRow> {
  @override
  void didUpdateWidget(FocusableTableRow old) {
    super.didUpdateWidget(old);
    if (old.selectedRow?._row == context) old.selectedRow!._row = null;
  }

  @override
  Widget build(BuildContext context) {
    widget.selectedRow?._row = context;
    return Semantics(
      focusable: true,
      focused: widget.focused,
      onTap: widget.onActivate,
      child: FocusRing(
        visible: widget.focused,
        radius: widget.radius,
        inset: widget.inset,
        child: widget.child,
      ),
    );
  }
}

/// 表格裡的一段列（[sliver]）。長的清單會卸掉捲遠的列，選取的列不在時，
/// 靠這裡登記的位置捲回去：[rowIn] 是 [sliver] 這麼寬時，選取的那一列離它的
/// 開頭多遠、多高；選取的列不在這一段時是 null。要捲的時候才問，不必每次選取
/// 變了就重建。
class SelectedRowSliver extends StatefulWidget {
  const SelectedRowSliver({
    super.key,
    required this.selectedRow,
    required this.rowIn,
    required this.sliver,
  });

  final SelectedRow selectedRow;
  final ({double top, double height})? Function(double width) rowIn;
  final Widget sliver;

  @override
  State<SelectedRowSliver> createState() => _SelectedRowSliverState();
}

class _SelectedRowSliverState extends State<SelectedRowSliver> {
  @override
  void initState() {
    super.initState();
    widget.selectedRow._places.add(this);
  }

  @override
  void didUpdateWidget(SelectedRowSliver old) {
    super.didUpdateWidget(old);
    if (old.selectedRow == widget.selectedRow) return;
    old.selectedRow._places.remove(this);
    widget.selectedRow._places.add(this);
  }

  @override
  void dispose() {
    widget.selectedRow._places.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.sliver;

  /// 選取的列在這一段時捲過去；不在就什麼都不做。
  void _reveal() {
    final list = context.findRenderObject()! as RenderSliver;
    final width = list.constraints.crossAxisExtent;
    if (widget.rowIn(width) case (:final top, :final height)?) {
      revealInPage(context, rect: Rect.fromLTWH(0, top, width, height));
    }
  }
}

/// 表格選取的那一列現在在哪裡；列畫出來時自己登記
/// （[FocusableTableRow.selectedRow]），長的清單另外登記它該在的位置
/// （[SelectedRowSliver]）。不用 GlobalKey：視窗跨過寬度分級時，它會在排版
/// 途中從舊的列搬到新的列，輔助功能開著時框架的斷言就一直跳。
///
/// 列不在畫面上時要等幾幀才捲得到。等的期間使用者可能又移動了選取、換了
/// 頁：新的一次一來，舊的就作廢；表格的焦點（[table]）不在了也作廢。
class SelectedRow {
  SelectedRow(this.table);

  final FocusNode table;

  BuildContext? _row;
  final _places = <_SelectedRowSliverState>{};

  /// 第幾次捲動，用來認出作廢的那些。
  int _turn = 0;
  bool _revealing = false;

  /// 選單剛打開，焦點還沒移過去。
  bool _opening = false;

  /// 等選取或焦點的變化畫出來，再把那一列捲到看得到的地方。只在使用者用
  /// 鍵盤移動或開選單時呼叫；切回 App、關掉選單時框架把焦點還回來，不捲。
  /// 回傳捲到了沒有：作廢或沒有那一列時是 false。
  Future<bool> reveal() async {
    final turn = ++_turn;
    _revealing = true;
    var done = false;
    // 列不在時先捲到它該在的位置，下一幀建出來再對準。清單的總長在捲到之前
    // 是估的，往底部跳可能先被截短，所以多試幾次。
    for (var i = 0; i < 6 && !done; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (turn != _turn) return false;
      if (!table.hasPrimaryFocus) break;
      if (_row case final row? when row.mounted) {
        revealInPage(row);
        done = true;
      } else {
        for (final place in _places) {
          place._reveal();
        }
      }
    }
    _revealing = false;
    return done;
  }

  /// 按下選單鍵（[isMenuKey]）：[open] 在選取那一列的左下角（螢幕座標）打開
  /// 選單。那一列看得到時馬上開，不然先捲出來；等的期間又按了方向鍵、表格
  /// 失去焦點或 [selection] 變了，就不開。按住不放與選單正要打開時不理。
  Future<void> openMenu(
    KeyEvent event, {
    required Object? Function() selection,
    required void Function(Offset at) open,
  }) async {
    if (event is! KeyDownEvent || _opening) return;
    final selected = selection();
    final now = _row;
    if (_revealing || now == null || !now.mounted || !isInSight(now)) {
      final revealed = reveal();
      final turn = _turn;
      if (!await revealed) return;
      // 捲到的位置下一幀才畫好。
      await WidgetsBinding.instance.endOfFrame;
      if (turn != _turn || !table.hasPrimaryFocus || selection() != selected) {
        return;
      }
    }
    final row = _row;
    if (row == null || !row.mounted) return;
    final box = row.findRenderObject()! as RenderBox;
    open(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
    // 焦點要到下一幀才進選單，在那之前再按一次會疊開第二層。
    _opening = true;
    for (var i = 0; i < 3 && table.hasPrimaryFocus; i++) {
      await WidgetsBinding.instance.endOfFrame;
    }
    _opening = false;
  }
}
