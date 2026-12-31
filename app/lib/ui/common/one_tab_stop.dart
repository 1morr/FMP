import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fmp/ui/shell/shell_page.dart';

/// 從外面把焦點放到 [OneTabStop] 的某一張上。
class OneTabStopController {
  _OneTabStopState? _state;

  /// 焦點在第幾張（或它裡面）；不在這一串是 null。
  int? get focused {
    final at = _state?._items.indexWhere((item) => item.hasFocus) ?? -1;
    return at < 0 ? null : at;
  }

  /// 那一張離得太遠時先捲過去。
  void focus(int index) => _state?._focus(index);
}

/// 一整串卡片只佔一個 Tab 停點：← → 換一張，分成 [columns] 欄時 ↑ ↓ 換一列，Home、
/// End 到頭尾；再按 Tab 才到那一張自己的按鈕。
class OneTabStop extends StatefulWidget {
  const OneTabStop({
    super.key,
    required this.count,
    required this.builder,
    this.columns,
    this.onFar,
    this.controller,
  });

  final int count;

  /// null 是只有一排。
  final int? columns;

  /// 要去的那一張離得太遠、還沒建出來：先捲過去，下一格再停在它上面。
  final ValueChanged<int>? onFar;
  final OneTabStopController? controller;

  /// 排好所有的卡片；第 index 張要用 item 包起來。
  final Widget Function(
    BuildContext context,
    Widget Function(int index, Widget child) item,
  )
  builder;

  @override
  State<OneTabStop> createState() => _OneTabStopState();
}

class _OneTabStopState extends State<OneTabStop> {
  /// 每一張一個，照順序；Tab 停在第 [_at] 張。
  final _items = <FocusNode>[];
  int _at = 0;
  late final _policy = _OnlyInside(
    () => _items.elementAtOrNull(math.max(0, math.min(_at, widget.count - 1))),
  );

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
  }

  @override
  void dispose() {
    if (widget.controller case final controller?
        when controller._state == this) {
      controller._state = null;
    }
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    if (event is KeyUpEvent ||
        keys.isShiftPressed ||
        keys.isAltPressed ||
        keys.isControlPressed ||
        keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final last = widget.count - 1;
    final columns = widget.columns;
    // 到不了的地方是範圍外的數字：按鍵照樣吃掉，焦點不動。
    final to = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => _at - 1,
      LogicalKeyboardKey.arrowRight => _at + 1,
      LogicalKeyboardKey.arrowUp when columns != null => _at - columns,
      // 最後一列比較短時，下面沒有對齊的就到最後一張。
      LogicalKeyboardKey.arrowDown when columns != null =>
        _at ~/ columns < last ~/ columns ? math.min(_at + columns, last) : -1,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => last,
      _ => null,
    };
    if (to == null) return KeyEventResult.ignored;
    _focus(to);
    return KeyEventResult.handled;
  }

  void _focus(int to) {
    if (to < 0 || to >= widget.count) return;
    final button = _button(_items[to]);
    if (button == null && widget.onFar != null) {
      widget.onFar!(to);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _button(_items[to])?.requestFocus();
        scheduleMicrotask(FocusMovedNotification.dispatchFromFocus);
      });
      return;
    }
    button?.requestFocus();
    // 等焦點真的移過去，頁面才知道要捲到哪裡。
    scheduleMicrotask(FocusMovedNotification.dispatchFromFocus);
  }

  /// [item] 裡最外面的那顆按鈕，也就是卡片自己。
  static FocusNode? _button(FocusNode item) {
    for (final child in item.children) {
      final found = child.canRequestFocus ? child : _button(child);
      if (found != null) return found;
    }
    return null;
  }

  Widget _item(int i, Widget child) => Focus(
    focusNode: _items[i],
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onFocusChange: (focused) {
      if (focused) _at = i;
    },
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    while (_items.length < widget.count) {
      _items.add(FocusNode(debugLabel: 'one tab stop ${_items.length}'));
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _onKey,
      child: FocusTraversalGroup(
        policy: _policy,
        child: widget.builder(context, _item),
      ),
    );
  }
}

/// Tab 只走 [current] 裡面的。不用 `ExcludeFocusTraversal`：它會把略過寫進卡片自己的
/// `FocusNode`，之後輪到它也走不到。
class _OnlyInside extends ReadingOrderTraversalPolicy {
  _OnlyInside(this.current);

  final FocusNode? Function() current;

  @override
  Iterable<FocusNode> sortDescendants(
    Iterable<FocusNode> descendants,
    FocusNode currentNode,
  ) {
    final item = current();
    return super.sortDescendants(
      descendants.where((node) => node.ancestors.contains(item)),
      currentNode,
    );
  }
}
