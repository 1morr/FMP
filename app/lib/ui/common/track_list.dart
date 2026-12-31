import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:fmp/ui/common/row_selection.dart';
import 'package:fmp/ui/common/selection_action_bar.dart';
import 'package:fmp/ui/common/table_focus.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:material_ui/material_ui.dart';

/// 清單的一列現在的樣子（給 `TrackRow`）。
typedef TrackListRowState = ({
  bool selected,

  /// 選了好幾列，這是其中一列。
  bool checked,
  bool focused,
  SelectedRow? selectedRow,
});

/// 一張桌面清單的選取、鍵盤焦點與按鍵。每一頁的清單都用它；怎麼播、開什麼選單、
/// 多的按鍵由頁面給，它不認得播放、佇列或 provider。
///
/// [K] 是一列的身分：一般是 `TrackRef`；佇列裡同一首歌可以排兩次，用那個位置
/// 的 id。清單有的列照畫面由上到下寫進 [order]。
///
/// 選取變了只通知聽它的列（[TrackListRow]），不必重建整張清單。
class TrackListController<K extends Object> extends ChangeNotifier {
  TrackListController({
    required this.onPlay,
    required this.onMenu,
    this.onKey,
    this.start,
    this.escapeClearsLast = true,
    String? debugLabel,
  }) : focus = FocusNode(debugLabel: debugLabel);

  /// ↩ 按在一列上。
  final void Function(K key) onPlay;

  /// 右鍵或選單鍵：對哪幾列（照畫面的順序）、選單開在哪裡（全域座標）。
  final void Function(List<K> keys, Offset at) onMenu;

  /// 這一頁多的按鍵，先問它；它不處理才輪到共用的。只在選了一列時問。
  final KeyEventResult Function(K anchor, KeyEvent event)? onKey;

  /// 用鍵盤走進清單、還沒選取時先選哪一列；沒給是第一列。
  final K? Function()? start;

  /// 只選著一列時 Esc 也清掉它。false 時留給外面（浮出的佇列面板靠 Esc 關）。
  final bool escapeClearsLast;

  /// 整張清單是一個 Tab 停點，焦點在這裡。
  final FocusNode focus;
  late final _keyboard = KeyboardFocus(focus, onEnter: _onEnter)
    ..addListener(notifyListeners);
  late final selectedRow = SelectedRow(focus);

  final _selection = RowSelection<K>();
  List<K> _order = const [];

  int get count => _selection.length;
  K? get anchor => _selection.anchor;
  bool contains(K key) => _selection.contains(key);

  /// 選到的，照畫面由上到下，不照選的先後。
  List<K> get selected => [
    for (final key in _order)
      if (_selection.contains(key)) key,
  ];

  List<K> get order => _order;

  /// 清單換了（移除、拖動、換歌、榜重抓）：選取跟著身分走，不在了的不算。原本有
  /// 選取的話，之後一定還有一列被選取、而且焦點在它上面，連按 Delete 才能一路刪：
  /// 選到的都不在了就選焦點那列，它也不在了就選原本的下一列，沒有就上一列。一次
  /// 拿掉好幾列時只設一次，結果才和拿掉的先後無關。在 build 裡設，不通知。
  set order(List<K> next) {
    if (identical(next, _order)) return;
    final old = _order;
    _order = next;
    final anchor = _selection.anchor;
    final hadSelection = !_selection.isEmpty;
    final there = next.toSet();
    _selection.retain(there);
    if (anchor == null) return;
    // 焦點原本那個位置之後的，再來是之前的，都由近到遠。
    final at = old.indexOf(anchor);
    final near = [
      ...old.skip(at),
      ...old.take(math.max(0, at)).toList().reversed,
    ].where(there.contains);
    if (hadSelection && _selection.isEmpty) {
      if (near.firstOrNull case final row?) _selection.only(row);
    } else if (!there.contains(anchor)) {
      final row = near.where(_selection.contains).firstOrNull;
      if (row ?? near.firstOrNull case final row?) _selection.moveAnchor(row);
    }
  }

  /// 開始聽鍵盤焦點；[TrackList] 掛上時叫。
  void _attach() => _keyboard;

  /// 用鍵盤走進清單、還沒有選取時選一列，外框才有地方畫：上次焦點所在的，沒有就
  /// 是 [start]。
  void _onEnter() {
    if (!_selection.isEmpty) return;
    if (anchor ?? _firstRow case final row?) {
      _selection.only(row);
      notifyListeners();
    }
  }

  K? get _firstRow => start?.call() ?? _order.firstOrNull;

  TrackListRowState stateOf(K key) {
    final here = key == anchor;
    return (
      selected: contains(key),
      checked: count > 1 && contains(key),
      focused: here && _keyboard.value,
      selectedRow: here ? selectedRow : null,
    );
  }

  /// 按住 ⌘ 或 ⇧ 點一列。
  void click(K key, {required bool toggle, required bool range}) {
    _selection.click(key, _order, toggle: toggle, range: range);
    focus.requestFocus();
    notifyListeners();
  }

  /// 用鍵盤移到 [key]：只選它，捲到看得到。
  void moveTo(K key) {
    _selection.only(key);
    notifyListeners();
    unawaited(selectedRow.reveal());
  }

  /// 觸控選好幾首時點一列：加減它，不動焦點。
  void toggle(K key) {
    _selection.click(key, _order, toggle: true, range: false);
    notifyListeners();
  }

  void clear() {
    if (_selection.isEmpty) return;
    _selection.clear();
    notifyListeners();
  }

  /// 在一列上按右鍵：按在選到的上面就對全部選到的，按在別列就只選那一列。
  void openMenu(K key, Offset at) {
    if (!contains(key)) {
      _selection.only(key);
      notifyListeners();
    }
    // 關掉選單後鍵盤接著從這裡走。
    focus.requestFocus();
    onMenu(selected, at);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !node.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    final anchor = this.anchor;
    if (anchor != null) {
      if (isMenuKey(event)) {
        unawaited(
          selectedRow.openMenu(
            event,
            selection: () => this.anchor,
            open: (at) => openMenu(anchor, at),
          ),
        );
        return KeyEventResult.handled;
      }
      if (onKey?.call(anchor, event) == KeyEventResult.handled) {
        return KeyEventResult.handled;
      }
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowDown
          when _order.isNotEmpty:
        final by = event.logicalKey == LogicalKeyboardKey.arrowDown ? 1 : -1;
        _selection.only(
          anchor == null
              ? _firstRow!
              : _order[(_order.indexOf(anchor) + by).clamp(
                  0,
                  _order.length - 1,
                )],
        );
        notifyListeners();
        unawaited(selectedRow.reveal());
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter
          when anchor != null:
        if (event is KeyDownEvent) onPlay(anchor);
      case LogicalKeyboardKey.escape when count > (escapeClearsLast ? 0 : 1):
        if (escapeClearsLast) {
          _selection.clear();
        } else {
          _selection.only(anchor ?? selected.first);
        }
        notifyListeners();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _keyboard.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// 清單的外框：把 [controller] 的鍵盤焦點接到 [child]（整頁或整張清單）上。
///
/// 給了 [onAction] 時，選到兩首以上就浮出動作列（[SelectionBarSlot]）；按了動作就
/// 清掉選取。
class TrackList<K extends Object> extends StatefulWidget {
  const TrackList({
    super.key,
    required this.controller,
    required this.child,
    this.onAction,
    this.removable = false,
  });

  final TrackListController<K> controller;

  /// 對選到的每一列（照畫面由上到下）做一件事；null 是這張清單沒有動作列。
  /// from 是動作列上那顆按鈕的位置（全域座標），回傳做了沒有：「加入歌單」取消時選取
  /// 還留著。
  final Future<bool> Function(TrackAction action, List<K> keys, Rect from)?
  onAction;

  /// 動作列有「移除」。
  final bool removable;
  final Widget child;

  @override
  State<TrackList<K>> createState() => _TrackListState<K>();
}

class _TrackListState<K extends Object> extends State<TrackList<K>> {
  @override
  void initState() {
    super.initState();
    widget.controller._attach();
  }

  @override
  Widget build(BuildContext context) => TableFocus(
    node: widget.controller.focus,
    selectedRow: widget.controller.selectedRow,
    isEmpty: widget.controller.order.isEmpty,
    onKeyEvent: widget.controller._onKey,
    child: widget.onAction == null
        ? widget.child
        : Stack(
            children: [
              Positioned.fill(child: widget.child),
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: widget.controller,
                  builder: (context, _) => SelectionBarSlot(
                    bar: widget.controller.count < 2
                        ? null
                        : SelectionActionBar(
                            key: const ValueKey('selection bar'),
                            count: widget.controller.count,
                            removable: widget.removable,
                            onAction: _act,
                            onClear: widget.controller.clear,
                          ),
                  ),
                ),
              ),
            ],
          ),
  );

  void _act(TrackAction action, Rect from) {
    final controller = widget.controller;
    final keys = controller.selected;
    unawaited(
      runOnSelection(
        action,
        () => widget.onAction!(action, keys, from),
        clear: () {
          if (mounted) controller.clear();
        },
      ),
    );
  }
}

/// 清單裡 [id] 那一列：選取或焦點變了，只有變的那幾列重建。
class TrackListRow<K extends Object> extends StatefulWidget {
  const TrackListRow({
    super.key,
    required this.controller,
    required this.id,
    required this.builder,
  });

  final TrackListController<K> controller;
  final K id;
  final Widget Function(BuildContext context, TrackListRowState state) builder;

  @override
  State<TrackListRow<K>> createState() => _TrackListRowState<K>();
}

class _TrackListRowState<K extends Object> extends State<TrackListRow<K>> {
  late TrackListRowState _drawn;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
  }

  @override
  void didUpdateWidget(TrackListRow<K> old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    old.controller.removeListener(_onChange);
    widget.controller.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (widget.controller.stateOf(widget.id) != _drawn) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _drawn = widget.controller.stateOf(widget.id);
    return widget.builder(context, _drawn);
  }
}
