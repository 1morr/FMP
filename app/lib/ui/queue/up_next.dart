import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/window_chrome.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/common/confirm_dialog.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/common/inert.dart';
import 'package:fmp/ui/common/row_selection.dart';
import 'package:fmp/ui/common/table_focus.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 佇列：接下來要播的歌（決定 0138），右側面板與播放頁共用。臨時播放時，被
/// 打斷的那首就是接下來的第一首，帶著它停在哪裡；播過的在上面，往上捲看得到。
/// 換歌後清單回到「接下來」的開頭。
///
/// 滑鼠移到一列上，時長換成移除與拖動把手；觸控按住拖動，其他動作在 ⋮。清單
/// 是一個 Tab 停點（`table_focus.dart`）：↑／↓ 選、↩ 播、Delete 移除、⌥↑／⌥↓
/// 移動。
class UpNext extends ConsumerStatefulWidget {
  const UpNext({
    super.key,
    this.bottom = FmpSpace.s6,
    this.inset = FmpSpace.s2,
  });

  /// 清單最後留白多少。
  final double bottom;

  /// 列底離封面多遠。
  final double inset;

  /// 被打斷的那首比一般的列高這麼多（多一條進度線）。
  static const _interruptedExtra = 6.0;
  static const _touchHeight = 72.0;

  static double rowHeight({required bool touch}) =>
      touch ? _touchHeight : TrackRow.height66;

  @override
  ConsumerState<UpNext> createState() => _UpNextState();
}

/// 清單的一項：佇列的第 [index] 首，或移除後正在收起的殘影（[ghost]）。
class _Item {
  const _Item(this.entry, this.index, {this.ghost});

  final QueueEntry entry;
  final int index;
  final _Ghost? ghost;
}

/// 移除的那首：立刻從佇列拿掉，畫面上留著收起高度並淡出（out 280；減少動態
/// 效果時只淡出）。
class _Ghost {
  _Ghost({
    required this.entry,
    required this.before,
    required this.played,
    required TickerProvider vsync,
  }) : controller = AnimationController(
         vsync: vsync,
         duration: FmpMotion.mid,
         animationBehavior: AnimationBehavior.preserve,
       ) {
    curve = CurvedAnimation(parent: controller, curve: FmpMotion.outCurve);
  }

  final QueueEntry entry;

  /// 原本排在它後面的那首；它是最後一首時是 null。
  final int? before;

  /// 在播過的那一段。
  final bool played;
  final AnimationController controller;
  late final CurvedAnimation curve;

  void dispose() {
    curve.dispose();
    controller.dispose();
  }
}

enum _MenuAction { play, moveToNext, remove, copyLink, openInBrowser }

class _UpNextState extends ConsumerState<UpNext> with TickerProviderStateMixin {
  static const _center = ValueKey('up-next');

  final _focus = FocusNode(debugLabel: 'up next');
  late final KeyboardFocus _keyboard;
  late final _selectedRow = SelectedRow(_focus);
  final _selection = RowSelection<int>();

  /// 依移除的順序；鍵是 [QueueEntry.id]。
  final _ghosts = <int, _Ghost>{};

  /// 正在拖動：項目數一變框架就取消拖動，收完的殘影放手後才拿掉。
  bool _reordering = false;

  /// 被打斷的那首回到清單時由上往下讓出位置；減少動態效果時只淡入。
  late final _slot = AnimationController(
    vsync: this,
    duration: FmpMotion.morph,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final _slotCurve = CurvedAnimation(
    parent: _slot,
    curve: FmpMotion.morphCurve,
  );

  ScrollController _scroll = ScrollController();

  /// 清單的開頭是哪一首；換了就回到開頭。
  Object? _start;

  QueueController get _queue => ref.read(queueProvider.notifier);

  bool get _touch => FormFactor.of(context).density == Density.touch;

  @override
  void initState() {
    super.initState();
    _slotCurve;
    _keyboard = KeyboardFocus(_focus)..addListener(_onKeyboardFocus);
  }

  @override
  void dispose() {
    for (final ghost in _ghosts.values) {
      ghost.dispose();
    }
    _slotCurve.dispose();
    _slot.dispose();
    _keyboard.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- 排列

  /// 正在臨時播放、而且佇列有回得去的那首。
  bool _interrupted(Queue queue) =>
      queue.currentIndex != null && ref.read(temporaryPlayProvider) != null;

  /// 「接下來」從佇列的第幾首開始。
  int _base(Queue queue) {
    final current = queue.currentIndex;
    if (current == null) return 0; // 佇列是空的。
    return _interrupted(queue) ? current : current + 1;
  }

  /// 播過的（由近到遠：畫面上從「接下來」往上排）與接下來的。
  ({List<_Item> played, List<_Item> upcoming}) _items(Queue queue) {
    final entries = queue.entries;
    final base = _base(queue);
    final played = [
      for (var i = 0; i < (queue.currentIndex ?? base); i++)
        _Item(entries[i], i),
    ];
    final upcoming = [
      for (var i = base; i < entries.length; i++) _Item(entries[i], i),
    ];
    // 連著移除時，前一個殘影要插在後一個之前，所以由新到舊放回去。
    for (final ghost in _ghosts.values.toList().reversed) {
      final list = ghost.played ? played : upcoming;
      final at = list.indexWhere((item) => item.entry.id == ghost.before);
      list.insert(
        at < 0 ? list.length : at,
        _Item(ghost.entry, -1, ghost: ghost),
      );
    }
    return (played: played.reversed.toList(), upcoming: upcoming);
  }

  /// 畫面上由上到下的每一列（[QueueEntry.id]）。
  List<int> _order(Queue queue) {
    final entries = queue.entries;
    return [
      for (var i = 0; i < (queue.currentIndex ?? entries.length); i++)
        entries[i].id,
      for (var i = _base(queue); i < entries.length; i++) entries[i].id,
    ];
  }

  int _indexOf(int id) =>
      ref.read(queueProvider).entries.indexWhere((entry) => entry.id == id);

  /// 被打斷的那首會接著播，要寫停在哪裡；設成從頭播時和一般的列一樣。
  bool get _resumes =>
      ref.read(temporaryPlayRewindProvider) != TemporaryPlayRewind.fromStart;

  double _extent(_Item item, {required bool interrupted}) {
    final reduced = FmpMotion.reduced(context);
    final height = UpNext.rowHeight(touch: _touch);
    if (item.ghost case final ghost?) {
      return reduced ? height : height * (1 - ghost.curve.value);
    }
    if (!interrupted) return height;
    return (height + (_resumes ? UpNext._interruptedExtra : 0)) *
        (reduced ? 1 : _slotCurve.value);
  }

  // ---------------------------------------------------------------- 動作

  void _remove(int id) {
    final queue = ref.read(queueProvider);
    final entries = queue.entries;
    final index = _indexOf(id);
    if (index < 0) return;
    // 移除選取的那列後，選取移到下一列（沒有就上一列），連按 Delete 能一路刪。
    if (_selection.anchor == id) {
      final order = _order(queue);
      final at = order.indexOf(id);
      final next = at + 1 < order.length ? at + 1 : at - 1;
      next >= 0 ? _selection.only(order[next]) : _selection.clear();
    }
    final ghost = _Ghost(
      entry: entries[index],
      before: index + 1 < entries.length ? entries[index + 1].id : null,
      played: index < _base(queue),
      vsync: this,
    );
    setState(() => _ghosts[id] = ghost);
    unawaited(_queue.remove(index));
    ghost.controller.forward().whenCompleteOrCancel(() {
      if (!_reordering) _dropFinishedGhosts();
    });
  }

  /// Delete：選取的每一首。要回去的那首最後才移除，前面的才不會換它。
  void _removeSelected() {
    final current = ref.read(queueProvider).current?.id;
    final ids = _order(ref.read(queueProvider)).where(_selection.contains);
    for (final id in [
      ...ids.where((id) => id != current),
      if (ids.contains(current)) current!,
    ]) {
      _remove(id);
    }
  }

  void _dropFinishedGhosts() {
    if (!mounted) return;
    final done = [
      for (final MapEntry(:key, :value) in _ghosts.entries)
        if (value.controller.isCompleted) key,
    ];
    if (done.isEmpty) return;
    setState(() {
      for (final id in done) {
        _ghosts.remove(id)!.dispose();
      }
    });
  }

  /// 把第 [from] 項拖到第 [to] 項（拿掉它之後算）。被打斷的那首一直是第一個，
  /// 不讓別的歌插到它前面：那樣會變成播過的。
  void _onReorder(List<_Item> items, int from, int to) {
    final moved = items[from];
    if (moved.ghost != null) return;
    final queue = ref.read(queueProvider);
    final before = ([...items]..removeAt(from)).take(to);
    final base = _base(queue);
    final target = base + before.where((item) => item.ghost == null).length;
    final first = _interrupted(queue) ? base + 1 : base;
    final index = target < first ? first : target;
    if (index != moved.index) _queue.move(moved.index, index);
  }

  /// ⌥↑／⌥↓：在同一段（播過的、接下來的）裡移一格。
  void _moveBy(int id, int by) {
    final queue = ref.read(queueProvider);
    final from = _indexOf(id);
    final to = from + by;
    final base = _base(queue);
    final interrupted = _interrupted(queue);
    if (interrupted && from == base) return;
    final (first, end) = from < base
        ? (0, queue.currentIndex ?? base)
        : (interrupted ? base + 1 : base, queue.entries.length);
    if (to >= first && to < end) _queue.move(from, to);
  }

  Future<void> _play(int id) async {
    final queue = ref.read(queueProvider);
    final index = _indexOf(id);
    if (index < 0) return;
    if (index == queue.currentIndex && _interrupted(queue)) {
      await _queue.returnToQueue();
    } else {
      await _queue.playAt(index);
    }
  }

  Future<void> _showMenu(int id, Offset at) async {
    final t = context.t;
    final queue = ref.read(queueProvider);
    final index = _indexOf(id);
    if (index < 0) return;
    final track = queue.entries[index].track;
    final current = queue.currentIndex;
    final run = trackActionRunner(context, ref);
    final action = await showGlassMenu<_MenuAction>(
      context: context,
      at: at,
      header: TrackSummary(track: track, touch: _touch),
      entries: [
        GlassMenuItem(
          value: _MenuAction.play,
          label: t.queue.playFromHere,
          icon: FmpIcons.play,
          shortcut: WindowChrome.enterKeyLabel,
        ),
        GlassMenuItem(
          value: _MenuAction.moveToNext,
          label: t.queue.moveToNext,
          icon: FmpIcons.nextUp,
          // 沒有目前那首、或已經是目前那首或緊接在它後面時，沒有可移的。
          enabled: current != null && index != current && index != current + 1,
        ),
        if (track.url != null) ...[
          const GlassMenuDivider(),
          GlassMenuItem(
            value: _MenuAction.copyLink,
            label: t.search.actions.copyLink,
            icon: FmpIcons.link,
          ),
          GlassMenuItem(
            value: _MenuAction.openInBrowser,
            label: t.search.actions.openInBrowser,
            icon: FmpIcons.external,
          ),
        ],
        const GlassMenuDivider(),
        GlassMenuItem(
          value: _MenuAction.remove,
          label: t.queue.remove,
          icon: FmpIcons.close,
          shortcut: 'Delete',
          destructive: true,
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _MenuAction.play:
        await _play(id);
      case _MenuAction.moveToNext:
        final now = _indexOf(id);
        if (now >= 0) _queue.moveToNext(now);
      case _MenuAction.remove:
        _remove(id);
      case _MenuAction.copyLink:
        await run(TrackAction.copyLink, [track]);
      case _MenuAction.openInBrowser:
        await run(TrackAction.openInBrowser, [track]);
    }
  }

  // ---------------------------------------------------------------- 鍵盤

  /// 用鍵盤移進清單時，還沒選取就選接下來的第一首（沒有就最近播過的），外框
  /// 才有地方畫。
  void _onKeyboardFocus() {
    if (_keyboard.value && _selection.anchor == null) {
      final queue = ref.read(queueProvider);
      final base = _base(queue);
      final order = _order(queue);
      if (order.isNotEmpty) {
        _selection.only(
          base < queue.entries.length ? queue.entries[base].id : order.last,
        );
      }
    }
    setState(() {});
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final id = _selection.anchor;
    if (event is KeyUpEvent || id == null || !node.hasPrimaryFocus) {
      return KeyEventResult.ignored;
    }
    final order = _order(ref.read(queueProvider));
    final at = order.indexOf(id);
    if (at < 0) return KeyEventResult.ignored;
    if (isMenuKey(event)) {
      unawaited(
        _selectedRow.openMenu(
          event,
          selection: () => _selection.anchor,
          open: (point) => _showMenu(id, point),
        ),
      );
      return KeyEventResult.handled;
    }
    final alt = HardwareKeyboard.instance.isAltPressed;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowDown:
        final by = event.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 1;
        if (alt) {
          _moveBy(id, by);
        } else {
          final to = (at + by).clamp(0, order.length - 1);
          setState(() => _selection.only(order[to]));
        }
        unawaited(_selectedRow.reveal());
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (event is KeyDownEvent) unawaited(_play(id));
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        _removeSelected();
        unawaited(_selectedRow.reveal());
      case LogicalKeyboardKey.escape when _selection.length > 1:
        setState(() => _selection.only(id));
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ---------------------------------------------------------------- 畫面

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(queueProvider);
    final temporary = ref.watch(temporaryPlayProvider);
    ref.watch(temporaryPlayRewindProvider);
    final interrupted = _interrupted(queue);
    ref.listen(temporaryPlayProvider.select((t) => t != null), (_, now) {
      if (now && ref.read(queueProvider).current != null) {
        _slot.forward(from: 0);
      }
    });
    _selection.retain(_order(queue));
    final start = (queue.current?.id, temporary != null, queue.shuffled);
    if (_start != start) {
      _start = start;
      final old = _scroll;
      _scroll = ScrollController();
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    final (:played, :upcoming) = _items(queue);

    final list = AnimatedBuilder(
      animation: Listenable.merge([
        _slotCurve,
        for (final ghost in _ghosts.values) ghost.controller,
      ]),
      builder: (context, _) => CustomScrollView(
        key: ValueKey(start),
        controller: _scroll,
        center: _center,
        slivers: [
          _section(
            played,
            interrupted: false,
            sliver: SliverVariedExtentList.builder(
              itemCount: played.length,
              itemExtentBuilder: (i, _) => i < played.length
                  ? _extent(played[i], interrupted: false)
                  : null,
              itemBuilder: (context, i) => _row(played[i], played: true),
            ),
          ),
          _section(
            upcoming,
            key: _center,
            interrupted: interrupted,
            sliver: SliverReorderableList(
              itemCount: upcoming.length,
              itemExtentBuilder: (i, _) => i < upcoming.length
                  ? _extent(upcoming[i], interrupted: interrupted && i == 0)
                  : null,
              onReorderItem: (from, to) => _onReorder(upcoming, from, to),
              onReorderStart: (_) => _reordering = true,
              onReorderEnd: (_) {
                _reordering = false;
                // 放下的這一幀之後再拿掉，免得和這次排序的重建撞在一起。
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => _dropFinishedGhosts(),
                );
              },
              proxyDecorator: (child, _, _) => _Lifted(child: child),
              itemBuilder: (context, i) => KeyedSubtree(
                key: ValueKey((
                  upcoming[i].entry.id,
                  upcoming[i].ghost != null,
                )),
                child: _row(
                  upcoming[i],
                  played: false,
                  slot: interrupted && i == 0,
                  drag: i,
                ),
              ),
            ),
          ),
          if (upcoming.isEmpty) const SliverToBoxAdapter(child: _NothingNext()),
          SliverToBoxAdapter(child: SizedBox(height: widget.bottom)),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(left: widget.inset, bottom: FmpSpace.s1),
          child: const _Header(),
        ),
        Expanded(
          // 清單不在頁面裡：捲到選取的列時不必讓出頁面的頂列與播放列。
          child: ShellInsets(
            padding: EdgeInsets.only(bottom: widget.bottom),
            topBar: const ShellTopBar(top: 0, height: 0, left: 0, right: 0),
            child: _touch
                ? list
                : TableFocus(
                    node: _focus,
                    selectedRow: _selectedRow,
                    isEmpty: played.isEmpty && upcoming.isEmpty,
                    onKeyEvent: _onKey,
                    child: list,
                  ),
          ),
        ),
      ],
    );
  }

  /// 登記選取的那列在這一段的哪裡，捲遠了也捲得回來。
  Widget _section(
    List<_Item> items, {
    Key? key,
    required bool interrupted,
    required Widget sliver,
  }) {
    final at = items.indexWhere(
      (item) => item.ghost == null && item.entry.id == _selection.anchor,
    );
    return SelectedRowSliver(
      key: key,
      selectedRow: at >= 0 ? _selectedRow : null,
      topIn: (_) => [
        for (var i = 0; i < at; i++)
          _extent(items[i], interrupted: interrupted && i == 0),
      ].fold(0, (sum, extent) => sum + extent),
      height: at < 0
          ? 0
          : _extent(items[at], interrupted: interrupted && at == 0),
      sliver: sliver,
    );
  }

  Widget _row(
    _Item item, {
    required bool played,
    bool slot = false,
    int? drag,
  }) {
    final entry = item.entry;
    final id = entry.id;
    final touch = _touch;
    final height =
        UpNext.rowHeight(touch: touch) +
        (slot && _resumes ? UpNext._interruptedExtra : 0);
    final ghost = item.ghost;
    final anchor = ghost == null && id == _selection.anchor;
    Widget row = TrackRow(
      track: entry.track,
      placeInQueue: true,
      height: height,
      titleLines: touch ? 1 : 2,
      inset: widget.inset,
      dim: played,
      pausedAt: slot && _resumes
          ? ref
                .read(temporaryPlayProvider)!
                .resumeAt(entry, ref.read(temporaryPlayRewindProvider))
          : null,
      selected: ghost == null && _selection.contains(id),
      focused: anchor && _keyboard.value,
      selectedRow: anchor ? _selectedRow : null,
      onSelect: ({required toggle, required range}) {
        setState(
          () => _selection.click(
            id,
            _order(ref.read(queueProvider)),
            toggle: toggle,
            range: range,
          ),
        );
        _focus.requestFocus();
      },
      onPlay: () => _play(id),
      onMenu: (at) => unawaited(_showMenu(id, at)),
      actions: [
        PlainIconButton(
          icon: FmpIcons.close,
          tooltip: context.t.queue.remove,
          size: TrackRow.actionSize,
          onTap: () => _remove(id),
        ),
        if (drag != null && !slot)
          ReorderableDragStartListener(
            index: drag,
            child: const _DragHandle(key: Key('queue-drag-handle')),
          ),
      ],
    );
    if (touch && drag != null && !slot && ghost == null) {
      row = ReorderableDelayedDragStartListener(index: drag, child: row);
    }
    if (ghost == null && !slot) return row;
    // 高度在變時列照原本的高排、上緣對齊，多的裁掉。
    return FadeTransition(
      opacity: ghost == null ? _slotCurve : ReverseAnimation(ghost.curve),
      child: Inert(
        inert: ghost != null,
        child: ClipRect(
          clipBehavior: _slot.isAnimating || ghost != null
              ? Clip.hardEdge
              : Clip.none,
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: height,
            maxHeight: height,
            child: row,
          ),
        ),
      ),
    );
  }
}

/// 「接下來」與 ⋯（清空佇列）。
class _Header extends ConsumerWidget {
  const _Header();

  Future<void> _clear(BuildContext context, WidgetRef ref) async {
    final t = context.t.queue.clearConfirm;
    final queue = ref.read(queueProvider.notifier);
    final confirmed = await showConfirmDialog(
      context,
      title: t.title,
      message: t.message(count: ref.read(queueProvider).entries.length),
      cancelLabel: t.cancel,
      confirmLabel: t.confirm,
      destructive: true,
    );
    if (confirmed) await queue.clear();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t.queue;
    final touch = FormFactor.of(context).density == Density.touch;
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              t.upNext,
              style: TextStyle(
                fontSize: touch ? 15.5 : 13,
                height: touch ? 20 / 15.5 : 17 / 13,
                fontWeight: FontWeight.w700,
                letterSpacing: 0,
                color: context.fmpColors.label,
              ),
            ),
          ),
        ),
        Builder(
          builder: (button) => PlainIconButton(
            key: const Key('queue-menu'),
            icon: FmpIcons.more,
            tooltip: t.more,
            size: touch ? 44 : 32,
            focusable: true,
            onTap: () async {
              final box = button.findRenderObject()! as RenderBox;
              final clear = await showGlassMenu<bool>(
                context: button,
                at: box.localToGlobal(box.size.bottomRight(Offset.zero)),
                entries: [
                  GlassMenuItem(
                    value: true,
                    label: t.clear,
                    icon: FmpIcons.trash,
                    destructive: true,
                    enabled: !ref.read(queueProvider).isEmpty,
                  ),
                ],
              );
              if ((clear ?? false) && context.mounted) {
                await _clear(context, ref);
              }
            },
          ),
        ),
      ],
    );
  }
}

class _NothingNext extends StatelessWidget {
  const _NothingNext();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(FmpSpace.s2),
    child: Text(
      context.t.player.nothingNext,
      style: context.fmpText.sub.copyWith(color: context.fmpColors.label2),
    ),
  );
}

class _DragHandle extends StatelessWidget {
  const _DragHandle({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.t.queue.dragHandle,
    child: MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: SizedBox.square(
        dimension: TrackRow.actionSize,
        child: Center(
          child: FmpIcon(
            FmpIcons.drag,
            size: 16,
            color: context.fmpColors.label2,
          ),
        ),
      ),
    ),
  );
}

/// 拖起來的那列：浮起的實心底。
class _Lifted extends StatelessWidget {
  const _Lifted({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: context.fmpColors.cell2,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, .25),
            blurRadius: 30,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: child,
    ),
  );
}
