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
import 'package:fmp/ui/common/drag_row.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/common/inert.dart';
import 'package:fmp/ui/common/table_focus.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/common/track_list.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/queue/queue_menu_bar.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 佇列：接下來要播的歌（決定 0138），右側面板與播放頁共用。臨時播放時，佇列的
/// 目前那首（被打斷的那首，或後來排到它前面的）是接下來的第一首，和其他列一樣
/// （決定 0154）；播過的在上面，往上捲看得到。換歌後清單回到「接下來」的開頭。
///
/// 滑鼠移到一列上，時長換成移除與拖動把手；觸控按住拖動，其他動作在 ⋮。清單
/// 是一個 Tab 停點（`track_list.dart`）：↑／↓ 選、↩ 播、Delete 移除、⌥↑／⌥↓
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

enum _MenuAction {
  play,
  moveToNext,
  moveUp,
  moveDown,
  addToPlaylist,
  remove,
  copyLink,
  openInBrowser,
}

class _UpNextState extends ConsumerState<UpNext> with TickerProviderStateMixin {
  static const _center = ValueKey('up-next');

  /// 每一列是 [QueueEntry.id]：同一首歌可以排兩次。
  late final _list = TrackListController<int>(
    debugLabel: 'up next',
    // Esc 還要關得掉浮出的面板。
    escapeClearsLast: false,
    start: _firstRow,
    onPlay: (id) => unawaited(_play(id)),
    onMenu: (ids, at) => unawaited(_showMenu(ids, at)),
    onKey: _onKey,
  );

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

  /// 「沒有接下來的歌」換成清單：那一行淡出、新的列淡入，都在同一個位置。
  late final _arrival = AnimationController(
    vsync: this,
    duration: FmpMotion.mid,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final _arrivalCurve = CurvedAnimation(
    parent: _arrival,
    curve: FmpMotion.outCurve,
  );

  late final QueueCommandsHolder _commands;
  bool _publishing = false;

  ScrollController _scroll = ScrollController();

  /// 清單的開頭是哪一首；換了就回到開頭。
  Object? _start;

  QueueController get _queue => ref.read(queueProvider.notifier);

  bool get _touch => FormFactor.of(context).density == Density.touch;

  @override
  void initState() {
    super.initState();
    _slotCurve;
    _arrivalCurve;
    _commands = ref.read(queueCommandsProvider.notifier);
    _list.addListener(_publishCommands);
  }

  @override
  void dispose() {
    for (final ghost in _ghosts.values) {
      ghost.dispose();
    }
    _slotCurve.dispose();
    _slot.dispose();
    _arrivalCurve.dispose();
    _arrival.dispose();
    _list.dispose();
    // 卸載途中不能改 provider。
    unawaited(Future.microtask(() => _commands.leave(this)));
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

  double _extent(_Item item, {required bool interrupted}) {
    final reduced = FmpMotion.reduced(context);
    final height = UpNext.rowHeight(touch: _touch);
    if (item.ghost case final ghost?) {
      return reduced ? height : height * (1 - ghost.curve.value);
    }
    if (!interrupted) return height;
    return height * (reduced ? 1 : _slotCurve.value);
  }

  // ---------------------------------------------------------------- 動作

  /// 由 [_removeAll] 呼叫：全部移完才告訴 [_list]。
  void _remove(int id) {
    final queue = ref.read(queueProvider);
    final entries = queue.entries;
    final index = _indexOf(id);
    if (index < 0) return;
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

  /// 要回去的那首最後才移除，前面的才不會換它。
  void _removeAll(List<int> ids) {
    final current = ref.read(queueProvider).current?.id;
    for (final id in [
      ...ids.where((id) => id != current),
      if (ids.contains(current)) current!,
    ]) {
      _remove(id);
    }
    // 選取馬上移到下一列，不等重建：連按 Delete 能一路刪。
    _list.order = _order(ref.read(queueProvider));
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

  /// 把第 [from] 項拖到第 [to] 項（拿掉它之後算）。
  void _onReorder(List<_Item> items, int from, int to) {
    final moved = items[from];
    if (moved.ghost != null) return;
    final queue = ref.read(queueProvider);
    final before = ([...items]..removeAt(from)).take(to);
    final index =
        _base(queue) + before.where((item) => item.ghost == null).length;
    if (index != moved.index) _queue.move(moved.index, index);
  }

  /// 在同一段（播過的、接下來的）裡移一格會到哪裡；到底了是 null。
  int? _stepFrom(int from, int by) {
    final queue = ref.read(queueProvider);
    final to = from + by;
    final base = _base(queue);
    final (first, end) = from < base
        ? (0, queue.currentIndex ?? base)
        : (base, queue.entries.length);
    return to >= first && to < end ? to : null;
  }

  /// ⌥↑／⌥↓：移一格。
  void _moveBy(int id, int by) {
    final from = _indexOf(id);
    if (from < 0) return;
    if (_stepFrom(from, by) case final to?) _queue.move(from, to);
  }

  Future<void> _play(int id) async {
    final index = _indexOf(id);
    if (index >= 0) await _queue.playAt(index);
  }

  Future<void> _showMenu(List<int> ids, Offset at) async {
    if (ids.isEmpty) return;
    final t = context.t;
    if (ids.length > 1) {
      final entries = ref.read(queueProvider).entries;
      final tracks = [
        for (final entry in entries)
          if (ids.contains(entry.id)) entry.track,
      ];
      final run = trackActionRunner(context, ref);
      final remove = await showGlassMenu<bool>(
        context: context,
        at: at,
        header: SelectionSummary(count: ids.length),
        entries: [
          GlassMenuItem(
            value: false,
            label: t.playlist.addTo.title,
            icon: FmpIcons.plus,
            submenu: playlistSubmenu(context, tracks),
          ),
          const GlassMenuDivider(),
          GlassMenuItem(
            value: true,
            label: t.queue.removeCount(count: ids.length),
            icon: FmpIcons.close,
            shortcut: 'Delete',
            destructive: true,
          ),
        ],
      );
      if (!mounted || remove == null) return;
      if (remove) return _removeAll(ids);
      await run(TrackAction.addToPlaylist, tracks);
      return;
    }
    final id = ids.single;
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
          // 沒有目前那首、或已經是目前那首、下一個要播的就是它時，沒有可
          // 移的。
          enabled:
              current != null &&
              index != current &&
              (_interrupted(queue) || index != current + 1),
        ),
        // 觸控按住拖動就好。
        if (!_touch) ...[
          GlassMenuItem(
            value: _MenuAction.moveUp,
            label: t.queue.moveUp,
            icon: FmpIcons.chevU,
            shortcut: WindowChrome.altShortcutLabel('↑'),
            enabled: _stepFrom(index, -1) != null,
          ),
          GlassMenuItem(
            value: _MenuAction.moveDown,
            label: t.queue.moveDown,
            icon: FmpIcons.chevD,
            shortcut: WindowChrome.altShortcutLabel('↓'),
            enabled: _stepFrom(index, 1) != null,
          ),
        ],
        GlassMenuItem(
          value: _MenuAction.addToPlaylist,
          label: t.playlist.addTo.title,
          icon: FmpIcons.plus,
          submenu: playlistSubmenu(context, [track]),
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
      case _MenuAction.moveUp:
        _moveBy(id, -1);
      case _MenuAction.moveDown:
        _moveBy(id, 1);
      case _MenuAction.addToPlaylist:
        await run(TrackAction.addToPlaylist, [track]);
      case _MenuAction.remove:
        _removeAll([id]);
      case _MenuAction.copyLink:
        await run(TrackAction.copyLink, [track]);
      case _MenuAction.openInBrowser:
        await run(TrackAction.openInBrowser, [track]);
    }
  }

  // ---------------------------------------------------------------- 鍵盤

  /// 用鍵盤移進清單時先選接下來的第一首，沒有就最近播過的。
  int? _firstRow() {
    final queue = ref.read(queueProvider);
    final base = _base(queue);
    return base < queue.entries.length
        ? queue.entries[base].id
        : _order(queue).lastOrNull;
  }

  KeyEventResult _onKey(int id, KeyEvent event) {
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowDown
          when HardwareKeyboard.instance.isAltPressed:
        _moveBy(id, event.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 1);
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        _removeAll(_list.selected);
      default:
        return KeyEventResult.ignored;
    }
    unawaited(_list.selectedRow.reveal());
    return KeyEventResult.handled;
  }

  /// 告訴 Mac 的選單列現在能對選到的那首做什麼；等這一格畫完，build 途中不能改
  /// provider。
  void _publishCommands() {
    if (_publishing || _touch) return;
    _publishing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _publishing = false;
      if (!mounted) return;
      // 沒有選取時（焦點那列被取消選取了）沒有東西可做。
      final id = _list.count == 0 ? null : _list.anchor;
      final at = id == null ? -1 : _indexOf(id);
      _commands.offer(
        this,
        at < 0
            ? null
            : QueueCommands(
                canMoveUp: _stepFrom(at, -1) != null,
                canMoveDown: _stepFrom(at, 1) != null,
                run: _runCommand,
              ),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _runCommand(QueueCommand command) {
    final id = _list.anchor;
    if (id == null) return;
    switch (command) {
      case QueueCommand.play:
        unawaited(_play(id));
      case QueueCommand.moveUp:
        _moveBy(id, -1);
      case QueueCommand.moveDown:
        _moveBy(id, 1);
      case QueueCommand.remove:
        _removeAll(_list.selected);
    }
  }

  /// 點「接下來」：捲遠了回到開頭。
  void _backToStart() {
    if (!_scroll.hasClients || _scroll.offset == 0) return;
    if (FmpMotion.reduced(context)) return _scroll.jumpTo(0);
    unawaited(
      _scroll.animateTo(
        0,
        duration: FmpMotion.morph,
        curve: FmpMotion.morphCurve,
      ),
    );
  }

  // ---------------------------------------------------------------- 畫面

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(queueProvider);
    final temporary = ref.watch(temporaryPlayProvider) != null;
    final interrupted = _interrupted(queue);
    ref.listen(temporaryPlayProvider.select((t) => t != null), (_, now) {
      if (now && ref.read(queueProvider).current != null) {
        _slot.forward(from: 0);
      }
    });
    ref.listen(queueProvider, (before, now) {
      if (before != null &&
          _base(before) >= before.entries.length &&
          _base(now) < now.entries.length) {
        _arrival.forward(from: 0);
      }
    });
    _list.order = _order(queue);
    _publishCommands();
    // 臨時播放時目前那首只是接下來的第一首，拖動換掉它時不回開頭。
    final start = (
      temporary ? null : queue.current?.id,
      temporary,
      queue.shuffled,
    );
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
        _arrivalCurve,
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
              proxyDecorator: (child, _, _) => DragWatch(
                onChanged: (dragging) {
                  _reordering = dragging;
                  if (dragging) return;
                  // 放下的這一幀之後再拿掉，免得和這次排序的重建撞在一起。
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _dropFinishedGhosts(),
                  );
                },
                child: LiftedRow(child: child),
              ),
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
          child: _Header(onTap: _backToStart),
        ),
        Expanded(
          // 清單不在頁面裡：捲到選取的列時不必讓出頁面的頂列與播放列。
          child: ShellInsets(
            padding: EdgeInsets.only(bottom: widget.bottom),
            topBar: const ShellTopBar(top: 0, height: 0, left: 0, right: 0),
            child: _touch ? list : TrackList(controller: _list, child: list),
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
    return SelectedRowSliver(
      key: key,
      selectedRow: _list.selectedRow,
      rowIn: (_) {
        final at = items.indexWhere(
          (item) => item.ghost == null && item.entry.id == _list.anchor,
        );
        if (at < 0) return null;
        double extent(int i) =>
            _extent(items[i], interrupted: interrupted && i == 0);
        var top = 0.0;
        for (var i = 0; i < at; i++) {
          top += extent(i);
        }
        return (top: top, height: extent(at));
      },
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
    final height = UpNext.rowHeight(touch: touch);
    final ghost = item.ghost;
    TrackRow draw(TrackListRowState state) => TrackRow(
      track: entry.track,
      placeInQueue: true,
      height: height,
      titleLines: touch ? 1 : 2,
      inset: widget.inset,
      dim: played,
      selected: state.selected,
      checked: state.checked,
      focused: state.focused,
      focusInset: true,
      selectedRow: state.selectedRow,
      onSelect: ({required toggle, required range}) =>
          _list.click(id, toggle: toggle, range: range),
      onPlay: () => _play(id),
      onMenu: (at) =>
          touch ? unawaited(_showMenu([id], at)) : _list.openMenu(id, at),
      actions: [
        PlainIconButton(
          icon: FmpIcons.close,
          tooltip: context.t.queue.remove,
          size: TrackRow.actionSize,
          onTap: () => _removeAll([id]),
        ),
        if (drag != null)
          ReorderableDragStartListener(
            index: drag,
            child: DragHandle(
              key: const Key('queue-drag-handle'),
              label: context.t.queue.dragHandle,
              size: TrackRow.actionSize,
            ),
          ),
      ],
    );
    Widget row = ghost != null
        ? draw((
            selected: false,
            checked: false,
            focused: false,
            selectedRow: null,
          ))
        : TrackListRow(
            controller: _list,
            id: id,
            builder: (_, state) => draw(state),
          );
    if (touch && drag != null && ghost == null) {
      row = ReorderableDelayedDragStartListener(index: drag, child: row);
    }
    if (_arrival.isAnimating && !played && ghost == null) {
      row = Stack(
        children: [
          FadeTransition(opacity: _arrivalCurve, child: row),
          if (drag == 0)
            FadeTransition(
              opacity: ReverseAnimation(_arrivalCurve),
              child: const IgnorePointer(child: _NothingNext()),
            ),
        ],
      );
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
  const _Header({required this.onTap});

  /// 點「接下來」。
  final VoidCallback onTap;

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
    final (button, line) = touch ? (44.0, 20.0) : (32.0, 17.0);
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              header: true,
              child: ShellButton(
                key: const Key('up-next-title'),
                onTap: onTap,
                focusRadius: 4,
                // 和右邊的 ⋯ 一樣高。
                hitPadding: EdgeInsets.symmetric(vertical: (button - line) / 2),
                builder: (context, _) => Text(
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
          ),
        ),
        Builder(
          builder: (anchor) => PlainIconButton(
            key: const Key('queue-menu'),
            icon: FmpIcons.more,
            tooltip: t.more,
            size: button,
            focusable: true,
            onTap: () async {
              final box = anchor.findRenderObject()! as RenderBox;
              final clear = await showGlassMenu<bool>(
                context: anchor,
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
