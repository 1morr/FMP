import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/playlist_sort.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover_shelf.dart' show sideSeeThroughProvider;
import 'package:fmp/ui/common/drag_row.dart';
import 'package:fmp/ui/common/empty_state.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/common/fmp_button.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/common/inert.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/name_field.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/common/table_focus.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/common/track_list.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/playlist/playlist_header.dart';
import 'package:fmp/ui/search/search_parts.dart' show PhoneSelectionBar;
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// 讀不到歌時頁面上寫的一句話，與「重試」；再試也沒有用時是 null。
typedef PlaylistProblem = ({String text, VoidCallback? onRetry});

/// 自己的歌單多出來的（[PlaylistView.own]）。
class OwnPlaylist {
  const OwnPlaylist({
    required this.onRename,
    required this.onAdd,
    required this.onRemove,
    required this.onMove,
    required this.onDelete,
    required this.empty,
    this.renaming = false,
  });

  /// 改好了；取消是 null。
  final ValueChanged<String?> onRename;

  /// 打開「加歌」。
  final VoidCallback onAdd;
  final ValueChanged<List<Track>> onRemove;

  /// 把一首移到另一首的後面；null 是移到最前面。
  final void Function(TrackRef track, TrackRef? after) onMove;
  final VoidCallback onDelete;

  /// 還沒有歌時標頭下面放什麼（sliver）；padding 是清單離兩側多遠。
  final List<Widget> Function(BuildContext context, EdgeInsets padding) empty;

  /// 一打開就在改名。
  final bool renaming;
}

/// 歌單頁（決定 0172）：有色的標頭、播放、找歌、排序與歌。音源的公開歌單與自己的
/// 歌單是同一頁，自己的多給一個 [own]：改名、加歌、移除、拖動、刪除、只看某個音源。
///
/// 視窗 [splitFrom] 以上標頭固定在左邊，歌在右邊捲。
class PlaylistView extends ConsumerStatefulWidget {
  const PlaylistView({
    super.key,
    required this.id,
    required this.sortKey,
    required this.heroTag,
    required this.title,
    required this.tracks,
    required this.onPlay,
    required this.onShuffle,
    this.coverUrl,
    this.coverPreviewUrl,
    this.pluginId,
    this.description,
    this.count,
    this.loading = false,
    this.complete = true,
    this.playable = true,
    this.problem,
    this.note,
    this.onNeedMore,
    this.onNeedAll,
    this.own,
    this.actions = const [],
    this.filters = const [],
    this.ranked = false,
    this.listTools = true,
  });

  static const splitFrom = 2100.0;

  /// 在佇列裡的身分（`QueueSource.id`）：正在播的是不是它。
  final Object id;

  /// 排序記在哪個名字下（[playlistSortsProvider]）。
  final String sortKey;
  final Object heroTag;
  final String title;
  final String? coverUrl;
  final String? coverPreviewUrl;

  /// 整張來自同一個音源時的符號。
  final String? pluginId;

  /// 標題下面的一句說明；整張榜用。
  final String? description;

  /// 「98 首，3 首無法播放」；還不知道是 null。
  final String? count;

  /// 讀到的歌，照歌單的順序。
  final List<Track> tracks;

  /// 正在讀（第一頁或後面的）。
  final bool loading;

  /// [tracks] 已經是全部。
  final bool complete;

  /// 有歌能播；false 時兩顆播放鈕停用，原因寫在 [count]。
  final bool playable;

  /// 讀不到的原因；有歌時寫在清單上面或後面，沒有歌時佔整個清單的位置。
  final PlaylistProblem? problem;

  /// 清單最後的一行字，例如太長、只列出一部分。
  final String? note;

  /// 播放全部，正在播時是暫停或繼續。
  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  /// 快捲到底了，要後面的歌。
  final VoidCallback? onNeedMore;

  /// 在找歌或排序，要全部的歌。
  final VoidCallback? onNeedAll;

  /// 使用者自己的歌單，改得了；裡面同一首只有一次。
  final OwnPlaylist? own;

  /// 播放鈕旁邊多的按鈕。
  final List<Widget> actions;

  /// 標頭下面的一排 chip，放不下時橫著捲；整張榜用它換榜。
  final List<Widget> filters;

  /// 每一列前面寫名次。
  final bool ranked;

  /// 有沒有找歌與排序。
  final bool listTools;

  @override
  ConsumerState<PlaylistView> createState() => _PlaylistViewState();
}

class _PlaylistViewState extends ConsumerState<PlaylistView>
    with TickerProviderStateMixin {
  final _scroll = ScrollController();
  final _query = TextEditingController();
  final _findFocus = FocusNode(debugLabel: 'find in playlist');
  final _pageFocus = FocusNode(
    debugLabel: 'playlist page',
    skipTraversal: true,
  );
  final _scrolled = ValueNotifier(false);
  late final _side = ref.read(sideSeeThroughProvider.notifier);

  late final _dock = ref.read(dockHiddenProvider.notifier);

  /// 每一列認什麼（[_keyOf]）：自己的歌單認歌，移除與拖動之後選取才跟著走；音源的認
  /// 歌單裡的位置，同一首可以放兩次。
  late final TrackListController<Object> _list = TrackListController(
    debugLabel: 'playlist',
    onPlay: (key) => unawaited(tapTrack(context, ref, _trackOf(key)!)),
    onMenu: (keys, at) => _showMenu(_tracksOf(keys), at),
    onKey: _onKey,
  );

  /// 歌第一次出現時淡入，蓋過骨架。
  late final _arrival = AnimationController(
    vsync: this,
    duration: FmpMotion.mid,
    value: widget.tracks.isEmpty ? 0 : 1,
    animationBehavior: AnimationBehavior.preserve,
  );

  /// 手機從「更多」打開了找歌。
  bool _finding = false;
  double _headerHeight = 0;

  /// 標頭裡的找歌展開著。
  bool _findOpen = false;

  /// 只看哪個音源，null 是全部。換一張歌單就回到全部。
  String? _source;

  /// 正在就地改名。
  late bool _renaming = widget.own?.renaming ?? false;

  /// 手機正在選好幾首、排順序：先照歌單自己的順序排，做完回到選的排序。
  bool _editing = false;

  /// 正在拖動：項目數一變框架就取消拖動，收完的殘影放手後才拿掉。
  bool _reordering = false;

  /// 上次算過的順序與它的依據。
  List<int> _shown = const [];
  (List<Track>, String, PlaylistSort, String?)? _shownFor;

  /// 畫出來的每一列：[_shown] 加上正在收起來的。
  List<_Entry> _rows = const [];

  /// 正在長回來的歌。
  final _entering = <Object, AnimationController>{};

  /// 正在收起來或長回來的列，每一次改動一個。
  final _folds = <AnimationController>{};

  @override
  void initState() {
    super.initState();
    _arrival;
    _dock;
    _scroll.addListener(_onScroll);
    _query.addListener(_onQuery);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
  }

  @override
  void didUpdateWidget(PlaylistView old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      // 換成另一份：選取不帶過去，歌重新淡入。
      _list.clear();
      _source = null;
      _query.clear();
      _arrival.value = 0;
      if (widget.tracks.isNotEmpty) unawaited(_arrival.forward());
    } else if (old.tracks.isEmpty && widget.tracks.isNotEmpty) {
      unawaited(_arrival.forward());
    } else if (widget.own != null && old.tracks != widget.tracks) {
      _foldChanged(old.tracks);
      if (_source != null && !_sources.contains(_source)) _source = null;
    }
    // 新的一頁回來之後可能還填不滿畫面。
    if (old.tracks != widget.tracks || old.loading != widget.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
    }
  }

  @override
  void dispose() {
    final side = _side;
    // 不能在卸載的途中改 provider。
    final dock = _dock;
    final editing = _editing;
    scheduleMicrotask(() {
      side.mark(this, under: false);
      if (editing) dock.set(false);
    });
    for (final fold in _folds) {
      fold.dispose();
    }
    _scroll.dispose();
    _query.dispose();
    _findFocus.dispose();
    _pageFocus.dispose();
    _scrolled.dispose();
    _arrival.dispose();
    _list.dispose();
    super.dispose();
  }

  Object _keyOf(int at) => widget.own == null ? at : widget.tracks[at].ref;

  Track? _trackOf(Object key) => key is int
      ? widget.tracks.elementAtOrNull(key)
      : widget.tracks.where((track) => track.ref == key).firstOrNull;

  List<Track> _tracksOf(List<Object> keys) {
    if (widget.own == null) return [for (final key in keys) ?_trackOf(key)];
    final wanted = keys.toSet();
    return [
      for (final at in _shown)
        if (wanted.contains(widget.tracks[at].ref)) widget.tracks[at],
    ];
  }

  void _showMenu(List<Track> tracks, Offset at) {
    final own = widget.own;
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    unawaited(
      showTrackActions(
        context,
        ref,
        tracks,
        at: at,
        onRemove: own == null ? null : () => own.onRemove(tracks),
        onSelect: phone && widget.listTools ? () => _edit(tracks.single) : null,
      ),
    );
  }

  /// 歌單裡有歌的音源，順序不跟著歌變；自己的歌單才能只看一個。
  List<String> get _sources {
    if (widget.own == null) return const [];
    final there = {for (final track in widget.tracks) track.ref.pluginId};
    return there.toList()..sort();
  }

  /// 照歌單自己的順序、每一首都看得到時才拖得動。
  bool get _movable =>
      widget.own != null &&
      _source == null &&
      _query.text.trim().isEmpty &&
      (_editing ||
          (ref.read(playlistSortsProvider)[widget.sortKey] ??
                  PlaylistSort.own) ==
              PlaylistSort.own);

  KeyEventResult _onKey(Object key, KeyEvent event) {
    final own = widget.own;
    if (own == null) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowDown
          when HardwareKeyboard.instance.isAltPressed:
        final up = event.logicalKey == LogicalKeyboardKey.arrowUp;
        final at = _shown.indexWhere((at) => _keyOf(at) == key);
        if (at >= 0 && _movable) _moveRow(at, at + (up ? -1 : 1));
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        final tracks = _tracksOf(_list.selected);
        if (tracks.isNotEmpty) own.onRemove(tracks);
      default:
        return KeyEventResult.ignored;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_list.selectedRow.reveal());
    });
    return KeyEventResult.handled;
  }

  /// 把畫面上第 [from] 首移到第 [to] 個位置。
  void _moveRow(int from, int to) {
    if (to < 0 || to >= _shown.length || from == to) return;
    final refs = [for (final at in _shown) widget.tracks[at].ref];
    final moved = refs.removeAt(from);
    refs.insert(to, moved);
    widget.own!.onMove(moved, to == 0 ? null : refs[to - 1]);
  }

  /// 手機開始選好幾首；[first] 是先選的那一首。
  void _edit([Track? first]) {
    _query.clear();
    _list.clear();
    setState(() {
      _editing = true;
      _finding = false;
      _source = null;
    });
    if (first != null) {
      final at = widget.tracks.indexWhere((t) => t.ref == first.ref);
      if (at >= 0) _list.toggle(_keyOf(at));
    }
    _dock.set(true);
    _pageFocus.requestFocus();
  }

  void _stopEditing() {
    if (!_editing) return;
    _list.clear();
    setState(() => _editing = false);
    _dock.set(false);
  }

  void _rename(String? name) {
    setState(() => _renaming = false);
    _pageFocus.requestFocus();
    widget.own?.onRename(name);
  }

  // ───── 移除與復原的過場 ─────

  /// [old] 變成現在的歌：不見的原地收起來，多出來的長回來。減少動態效果時直接換。
  void _foldChanged(List<Track> old) {
    if (FmpMotion.reduced(context)) return;
    final now = {for (final track in widget.tracks) track.ref};
    final before = {for (final track in old) track.ref};
    final gone = [
      for (final row in _rows)
        if (!row.leaving && !now.contains(row.key)) row,
    ];
    if (gone.isNotEmpty) {
      final fold = _fold(FmpMotion.rowLeave);
      for (final row in gone) {
        row.fold = fold;
        row.leaving = true;
      }
    }
    final added = now.difference(before);
    if (added.isNotEmpty) {
      final fold = _fold(FmpMotion.rowReturn);
      for (final key in added) {
        _entering[key] = fold;
      }
    }
  }

  AnimationController _fold(Duration duration) {
    final fold = AnimationController(vsync: this, duration: duration);
    _folds.add(fold);
    fold
      ..addStatusListener((status) {
        if (status.isCompleted && !_reordering) _dropFinished();
      })
      ..forward();
    return fold;
  }

  void _dropFinished() {
    if (!mounted) return;
    final done = _folds.where((fold) => fold.isCompleted).toSet();
    if (done.isEmpty) return;
    setState(() {
      _folds.removeAll(done);
      _entering.removeWhere((_, fold) => done.contains(fold));
      _rows = [
        for (final row in _rows)
          if (!row.leaving || !done.contains(row.fold))
            row..fold = done.contains(row.fold) ? null : row.fold,
      ];
    });
    for (final fold in done) {
      fold.dispose();
    }
  }

  /// 現在看得到的列，正在收起來的留在原本的上一列後面。
  void _mergeRows({required bool keepLeaving}) {
    final old = _rows;
    final there = {for (final at in _shown) _keyOf(at)};
    final rows = [
      for (final at in _shown)
        _Entry(_keyOf(at), widget.tracks[at], at)..fold = _entering[_keyOf(at)],
    ];
    if (keepLeaving) {
      for (final (i, row) in old.indexed) {
        if (!row.leaving || there.contains(row.key)) continue;
        final before = i == 0
            ? -1
            : rows.indexWhere((r) => r.key == old[i - 1].key);
        rows.insert(before + 1, row);
      }
    }
    _rows = rows;
  }

  void _onScroll() {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final split = _split(context);
    _scrolled.value =
        !split && _headerHeight > 0 && position.pixels > _headerHeight - 64;
    // 有色的標頭在側欄底下時側欄才需要真的玻璃（決定 0144）。
    _side.mark(
      this,
      under:
          FormFactor.of(context).density == Density.pointer &&
          (ModalRoute.isCurrentOf(context) ?? true) &&
          (split || position.pixels < _headerHeight),
    );
    if (widget.complete || widget.loading || widget.problem != null) return;
    if (position.extentAfter < position.viewportDimension * 1.5) {
      widget.onNeedMore?.call();
    }
  }

  void _onQuery() {
    setState(() {});
    if (_query.text.trim().isNotEmpty) _needAll();
  }

  void _needAll() {
    if (!widget.complete) widget.onNeedAll?.call();
  }

  static bool _split(BuildContext context) =>
      MediaQuery.sizeOf(context).width - InterfaceScale.slackOf(context) >=
          PlaylistView.splitFrom &&
      FormFactor.of(context).widthClass == WidthClass.wide;

  /// 畫面上由上到下是歌單的第幾首：先篩出找的，再照排序。
  List<int> _visible(PlaylistSort sort) {
    final query = _query.text.trim().toLowerCase();
    final basis = (widget.tracks, query, sort, _source);
    if (basis == _shownFor) return _shown;
    final last = _shownFor;
    _shownFor = basis;
    final tracks = widget.tracks;
    _shown = sort.order(tracks, [
      for (var i = 0; i < tracks.length; i++)
        if ((_source == null || tracks[i].ref.pluginId == _source) &&
            (query.isEmpty ||
                '${tracks[i].title} ${tracks[i].author}'.toLowerCase().contains(
                  query,
                )))
          i,
    ]);
    _list.order = [for (final at in _shown) _keyOf(at)];
    _mergeRows(
      keepLeaving:
          last != null &&
          last.$2 == query &&
          last.$3 == sort &&
          last.$4 == _source,
    );
    return _shown;
  }

  Future<void> _chooseSort(BuildContext button, PlaylistSort now) async {
    final box = button.findRenderObject()! as RenderBox;
    final touch = FormFactor.of(context).density == Density.touch;
    final corner = box.localToGlobal(box.size.bottomRight(Offset.zero));
    final sorts = ref.read(playlistSortsProvider.notifier);
    final t = context.t;
    final chosen = await showGlassMenu<PlaylistSort>(
      context: context,
      at: corner - Offset(glassMenuWidth(touch: touch), -FmpSpace.s1),
      origin: corner,
      entries: [
        for (final sort in PlaylistSort.values)
          GlassMenuItem(
            value: sort,
            label: _sortName(t, sort),
            checked: sort == now,
          ),
      ],
    );
    if (chosen == null || !mounted) return;
    if (chosen != PlaylistSort.own) _needAll();
    unawaited(sorts.choose(widget.sortKey, chosen));
  }

  static String _sortName(Translations t, PlaylistSort sort) => switch (sort) {
    PlaylistSort.own => t.playlist.sort.own,
    PlaylistSort.title => t.playlist.sort.title,
    PlaylistSort.author => t.playlist.sort.author,
    PlaylistSort.duration => t.playlist.sort.duration,
  };

  /// 「更多」：自己的歌單的改名與刪除；手機的找歌、排序、選取也收在裡面。
  Future<void> _more(BuildContext button, PlaylistSort now) async {
    final form = FormFactor.of(context);
    final phone = form.widthClass == WidthClass.narrow;
    final box = button.findRenderObject()! as RenderBox;
    final corner = box.localToGlobal(box.size.bottomRight(Offset.zero));
    final t = context.t.playlist;
    final own = widget.own;
    final tools = phone && widget.listTools && widget.tracks.isNotEmpty;
    final chosen = await showGlassMenu<_More>(
      context: context,
      at:
          corner -
          Offset(
            glassMenuWidth(touch: form.density == Density.touch),
            -FmpSpace.s1,
          ),
      origin: corner,
      entries: [
        if (tools) ...[
          GlassMenuItem(
            value: _More.find,
            label: t.find,
            icon: FmpIcons.search,
          ),
          GlassMenuItem(
            value: _More.sort,
            label: t.sort.label(sort: _sortName(context.t, now)),
            icon: FmpIcons.sort,
          ),
          GlassMenuItem(
            value: _More.select,
            label: own == null ? t.select : t.arrange,
            icon: FmpIcons.select,
          ),
        ],
        if (own != null) ...[
          GlassMenuItem(
            value: _More.rename,
            label: t.rename,
            icon: FmpIcons.pencil,
          ),
          const GlassMenuDivider(),
          GlassMenuItem(
            value: _More.delete,
            label: t.delete,
            icon: FmpIcons.trash,
            destructive: true,
          ),
        ],
      ],
    );
    if (chosen == null || !mounted) return;
    switch (chosen) {
      case _More.find:
        setState(() => _finding = true);
        _findFocus.requestFocus();
      case _More.sort:
        if (button.mounted) await _chooseSort(button, now);
      case _More.select:
        _edit();
      case _More.rename:
        setState(() => _renaming = true);
      case _More.delete:
        own!.onDelete();
    }
  }

  void _back() {
    if (_editing) return _stopEditing();
    final router = GoRouter.of(context);
    router.canPop() ? router.pop() : router.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    final form = FormFactor.of(context);
    final phone = form.widthClass == WidthClass.narrow;
    final touch = form.density == Density.touch;
    final insets = ShellInsets.of(context);
    final sort =
        ref.watch(
          playlistSortsProvider.select((sorts) => sorts[widget.sortKey]),
        ) ??
        PlaylistSort.own;
    // 視窗變寬了就沒有手機的編輯模式。
    if (_editing && !phone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _stopEditing();
      });
    }
    final visible = _visible(_editing ? PlaylistSort.own : sort);
    // 蓋住、露出來時重看一次側欄要不要玻璃。
    ModalRoute.isCurrentOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());

    final split = _split(context);
    final header = _Measured(
      onHeight: (height) => _headerHeight = height,
      child: PlaylistField(
        coverUrl: widget.coverPreviewUrl ?? widget.coverUrl,
        child: split
            ? _sideHeader(context, insets, sort)
            : phone
            ? _phoneHeader(context, insets, sort)
            : _wideHeader(context, insets, sort),
      ),
    );
    final slivers = [
      if (!split) SliverToBoxAdapter(child: header),
      if (widget.filters.isNotEmpty)
        SliverToBoxAdapter(
          child: _filters(insets, widget.filters, split: split),
        )
      else if (_sourceChips(context) case final chips when chips.isNotEmpty)
        SliverToBoxAdapter(child: _filters(insets, chips, split: split)),
      SliverToBoxAdapter(child: _tools(context, phone: phone)),
      ..._songs(context, visible, touch: touch),
    ];
    Widget list = CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverPadding(
          padding: split
              ? EdgeInsets.fromLTRB(FmpSpace.s8, insets.top, insets.right, 0)
              : EdgeInsets.zero,
          sliver: SliverMainAxisGroup(slivers: slivers),
        ),
        SliverToBoxAdapter(child: SizedBox(height: insets.bottom)),
      ],
    );
    list = NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.depth == 0) _onScroll();
        return false;
      },
      child: NotificationListener<FocusMovedNotification>(
        onNotification: (moved) {
          revealInPage(moved.target);
          return true;
        },
        child: list,
      ),
    );
    if (split) {
      list = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: insets.left + 352, child: header),
          Expanded(
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1360),
                child: list,
              ),
            ),
          ),
        ],
      );
    }
    if (!touch) {
      list = TrackList(
        controller: _list,
        removable: widget.own != null,
        onAction: (action, keys, from) =>
            _runOn(action, _tracksOf(keys), from: from),
        child: FocusTraversalGroup(child: list),
      );
    }
    final page = CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _back},
      // 剛打開還沒選到任何東西時，Esc 也要返回。
      child: Focus(
        focusNode: _pageFocus,
        autofocus: true,
        includeSemantics: false,
        child: ColoredBox(
          color: context.fmpColors.bg,
          child: Stack(
            children: [
              Positioned.fill(child: list),
              ..._topBar(context, phone: phone, touch: touch),
              if (phone)
                Positioned(
                  left: 14,
                  right: 14,
                  bottom:
                      18 +
                      math.max(
                        0,
                        MediaQuery.viewPaddingOf(context).bottom - 34,
                      ),
                  child: AppearSwitcher(
                    child: _editing
                        ? _EditBar(
                            key: const ValueKey('edit bar'),
                            list: _list,
                            removable: widget.own != null,
                            onAction: (action, from) => unawaited(
                              _runOn(
                                action,
                                _tracksOf(_list.selected),
                                from: from,
                                thenDone: true,
                              ),
                            ),
                            onDone: _stopEditing,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return PopScope(
      canPop: !_editing,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _stopEditing();
      },
      child: page,
    );
  }

  /// 對選到的 [tracks] 做 [action]；[thenDone] 時做了就離開編輯模式。
  Future<bool> _runOn(
    TrackAction action,
    List<Track> tracks, {
    required Rect from,
    bool thenDone = false,
  }) async {
    if (tracks.isEmpty) return false;
    if (action == TrackAction.removeFromPlaylist) {
      if (thenDone) _list.clear();
      widget.own!.onRemove(tracks);
      return true;
    }
    final did = await trackActionRunner(context, ref, from: from)(
      action,
      tracks,
    );
    if (did && thenDone && mounted) _stopEditing();
    return did;
  }

  // ───── 標頭 ─────

  /// 封面離頂多遠：在頂列（返回鈕）下面 16。
  static double _headerTop(BuildContext context) {
    final bar = ShellInsets.topBarOf(context);
    return bar.top + bar.height + FmpSpace.s4;
  }

  Widget _wideHeader(
    BuildContext context,
    EdgeInsets insets,
    PlaylistSort sort,
  ) => LayoutBuilder(
    builder: (context, box) {
      final small =
          box.maxWidth - insets.horizontal - InterfaceScale.slackOf(context) <=
          720;
      return Padding(
        padding: EdgeInsets.fromLTRB(
          insets.left,
          _headerTop(context),
          insets.right,
          FmpSpace.s6,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _cover(small ? 140 : 176),
            const SizedBox(width: FmpSpace.s6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _title(context),
                  _description(context),
                  _count(context),
                  const SizedBox(height: FmpSpace.s4),
                  if (_hasButtons)
                    Row(
                      spacing: FmpSpace.s2,
                      children: [
                        Expanded(
                          child: Row(
                            spacing: FmpSpace.s2,
                            children: _buttons(
                              context,
                              sort,
                              compact:
                                  small ||
                                  MediaQuery.sizeOf(context).width -
                                          InterfaceScale.slackOf(context) <=
                                      900,
                            ),
                          ),
                        ),
                        if (widget.tracks.isNotEmpty || widget.loading)
                          ..._listTools(context, sort),
                      ],
                    )
                  else
                    SizedBox(
                      height: PlaylistRoundButton.sizeOf(
                        touch: FormFactor.of(context).density == Density.touch,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _phoneHeader(
    BuildContext context,
    EdgeInsets insets,
    PlaylistSort sort,
  ) => Padding(
    padding: EdgeInsets.fromLTRB(
      insets.left,
      _headerTop(context) - FmpSpace.s2,
      insets.right,
      FmpSpace.s4,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: _cover(160)),
        const SizedBox(height: FmpSpace.s4),
        _title(context, centered: true),
        _description(context, centered: true),
        _count(context, centered: true),
        const SizedBox(height: FmpSpace.s4),
        if (_hasButtons)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: FmpSpace.s2,
            children: _buttons(context, sort, compact: true, phone: true),
          ),
      ],
    ),
  );

  /// 很寬的視窗：標頭是左邊固定的一欄。
  Widget _sideHeader(
    BuildContext context,
    EdgeInsets insets,
    PlaylistSort sort,
  ) => SizedBox.expand(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        insets.left,
        _headerTop(context),
        FmpSpace.s8,
        insets.bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cover(320),
          const SizedBox(height: FmpSpace.s6),
          _title(context),
          _description(context),
          _count(context),
          const SizedBox(height: FmpSpace.s4),
          if (_hasButtons)
            Wrap(
              spacing: FmpSpace.s2,
              runSpacing: FmpSpace.s2,
              children: [
                ..._buttons(context, sort, compact: false, wrap: true),
                if (widget.tracks.isNotEmpty || widget.loading)
                  ..._listTools(context, sort),
              ],
            ),
        ],
      ),
    ),
  );

  Widget _cover(double size) => PlaylistCover(
    url: widget.coverUrl,
    previewUrl: widget.coverPreviewUrl,
    size: size,
    heroTag: widget.heroTag,
  );

  bool get _hasButtons =>
      widget.tracks.isNotEmpty || widget.loading || widget.own != null;

  /// 找歌與排序以外的按鈕。[compact] 時「加歌」只剩圖示，找歌展開時只留播放全部。
  List<Widget> _buttons(
    BuildContext context,
    PlaylistSort sort, {
    required bool compact,
    bool phone = false,
    bool wrap = false,
  }) {
    final t = context.t.playlist;
    final own = widget.own;
    final empty = widget.tracks.isEmpty && !widget.loading;
    // 字放得很大時按鈕先縮，不擠出去。
    Widget fit(Widget child) => wrap ? child : Flexible(child: child);
    final more = PlaylistRoundButton(
      icon: FmpIcons.more,
      tooltip: t.more,
      onTap: (button) => unawaited(_more(button, sort)),
    );
    final add = own == null
        ? null
        : PlaylistButton(
            label: t.add,
            icon: FmpIcons.plus,
            primary: empty,
            compact: compact,
            onTap: own.onAdd,
          );
    if (empty) return [if (add != null) fit(add), if (own != null) more];
    final play = _playButtons(context);
    if (compact && !phone && _findOpen) return [fit(play.first)];
    return [
      for (final button in play) fit(button),
      ...widget.actions,
      if (add != null) compact ? add : fit(add),
      if (own != null || phone && widget.listTools) more,
    ];
  }

  Widget _title(BuildContext context, {bool centered = false}) {
    final style = TextStyle(
      fontSize: centered ? 22 : 29,
      height: centered ? 27 / 22 : 35 / 29,
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
      color: context.fmpColors.label,
    );
    if (_renaming) {
      return _TitleGlow(
        editing: true,
        child: NameField.bare(
          hint: context.t.shell.library.nameHint,
          initial: widget.title,
          style: style,
          maxLines: 3,
          textAlign: centered ? TextAlign.center : TextAlign.start,
          onDone: _rename,
        ),
      );
    }
    final title = Tooltip(
      message: widget.title,
      waitDuration: const Duration(seconds: 1),
      child: PreservedSwitcher(
        alignment: centered ? Alignment.topCenter : Alignment.topLeft,
        child: Text(
          widget.title,
          key: ValueKey(widget.title),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          textAlign: centered ? TextAlign.center : null,
          style: style,
        ),
      ),
    );
    return Semantics(
      header: true,
      child: widget.own == null
          ? title
          : Align(
              alignment: centered ? Alignment.topCenter : Alignment.topLeft,
              heightFactor: 1,
              child: ShellButton(
                onTap: () => setState(() => _renaming = true),
                label: context.t.playlist.renameLabel(name: widget.title),
                focusRadius: 8,
                builder: (context, hovered) => _TitleGlow(
                  shown: hovered,
                  child: ExcludeSemantics(child: title),
                ),
              ),
            ),
    );
  }

  Widget _description(BuildContext context, {bool centered = false}) {
    final description = widget.description;
    if (description == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: FmpSpace.s2),
      child: PreservedSwitcher(
        alignment: centered ? Alignment.topCenter : Alignment.topLeft,
        child: Text(
          description,
          key: ValueKey(description),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: centered ? TextAlign.center : null,
          style: TextStyle(
            fontSize: 13,
            height: 17 / 13,
            letterSpacing: 0,
            color: context.fmpColors.label,
          ),
        ),
      ),
    );
  }

  Widget _count(BuildContext context, {bool centered = false}) {
    final count = widget.count;
    // 自己的歌單還沒有歌：不寫首數，也不留那一行。
    if (count == null && !widget.loading && widget.own != null) {
      return const SizedBox.shrink();
    }
    // 數字晚一點才知道時位置先留著，按鈕不會往下跳。
    return Padding(
      padding: const EdgeInsets.only(top: FmpSpace.s2),
      child: SizedBox(
        height: MediaQuery.textScalerOf(context).scale(17),
        child: Row(
          mainAxisAlignment: centered
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          spacing: FmpSpace.s1,
          children: [
            if (count != null || widget.loading)
              if (widget.pluginId case final id?)
                SourceMarkIcon(pluginId: id, size: 13),
            Flexible(
              child: PreservedSwitcher(
                alignment: Alignment.centerLeft,
                child: Text(
                  count ?? '',
                  key: ValueKey(count),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 17 / 13,
                    letterSpacing: 0,
                    color: context.fmpColors.label2,
                  ).tabular,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _playButtons(BuildContext context) {
    final t = context.t;
    final now = ref.watch(sourceStateProvider(widget.id));
    return [
      PlaylistButton(
        primary: true,
        loading: now == NowState.loading,
        label: now == NowState.playing
            ? t.nowPlaying.pause
            : t.playlist.playAll,
        icon: now == NowState.playing ? FmpIcons.pause : FmpIcons.play,
        onTap: widget.playable ? widget.onPlay : null,
      ),
      PlaylistButton(
        label: t.playlist.shuffle,
        icon: FmpIcons.shuffle,
        onTap: widget.playable ? widget.onShuffle : null,
      ),
    ];
  }

  List<Widget> _listTools(BuildContext context, PlaylistSort sort) {
    if (!widget.listTools) return const [];
    final t = context.t.playlist;
    return [
      PlaylistFindField(
        controller: _query,
        focusNode: _findFocus,
        hint: t.find,
        clearLabel: t.clearFind,
        onOpen: (open) => setState(() => _findOpen = open),
      ),
      PlaylistRoundButton(
        icon: FmpIcons.sort,
        tooltip: t.sort.label(sort: _sortName(context.t, sort)),
        onTap: (button) => unawaited(_chooseSort(button, sort)),
      ),
    ];
  }

  // ───── 清單 ─────

  /// 放不下時手機橫著捲，其他換行。
  /// 自己的歌單有兩個以上的音源時，只看其中一個。
  List<Widget> _sourceChips(BuildContext context) {
    final sources = _sources;
    if (sources.length < 2 || _editing) return const [];
    final table = FormFactor.of(context).density == Density.pointer;
    Widget chip(String? id, String label) => FilterChipButton.roomy(
      label: label,
      pluginId: id,
      on: _source == id,
      table: table,
      onTap: () => setState(() => _source = id),
    );
    return [
      chip(null, context.t.search.all),
      for (final id in sources)
        if (ref.watch(pluginManifestProvider(id)) case final manifest)
          chip(id, manifest?.mark?.short ?? manifest?.name ?? id),
    ];
  }

  Widget _filters(
    EdgeInsets insets,
    List<Widget> filters, {
    required bool split,
  }) {
    final sides = split
        ? EdgeInsets.zero
        : EdgeInsets.only(left: insets.left, right: insets.right);
    return Padding(
      padding: const EdgeInsets.only(top: FmpSpace.s4),
      child: FormFactor.of(context).widthClass == WidthClass.narrow
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: sides,
              child: Row(spacing: FmpSpace.s2, children: filters),
            )
          : Padding(
              padding: sides,
              child: Wrap(
                spacing: FmpSpace.s2,
                runSpacing: FmpSpace.s2,
                children: filters,
              ),
            ),
    );
  }

  /// 標頭和清單之間：手機的找歌，與「沒有網路」。
  Widget _tools(BuildContext context, {required bool phone}) {
    final insets = ShellInsets.of(context);
    final problem = widget.tracks.isEmpty || !widget.complete
        ? null
        : widget.problem;
    final finding = phone && (_finding || _query.text.isNotEmpty);
    return Padding(
      padding: _split(context)
          ? EdgeInsets.zero
          : EdgeInsets.only(left: insets.left, right: insets.right),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: widget.filters.isEmpty ? FmpSpace.s3 : FmpSpace.s2),
          if (problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: FmpSpace.s2),
              child: _ProblemLine(problem),
            ),
          if (finding)
            Padding(
              padding: const EdgeInsets.only(bottom: FmpSpace.s2),
              child: PlaylistFindField(
                wide: true,
                controller: _query,
                focusNode: _findFocus,
                onLeave: () {
                  setState(() => _finding = false);
                  _pageFocus.requestFocus();
                },
                hint: context.t.playlist.find,
                clearLabel: context.t.playlist.clearFind,
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _songs(
    BuildContext context,
    List<int> visible, {
    required bool touch,
  }) {
    final t = context.t;
    final extent = touch ? TrackRow.touchHeight : TrackRow.height66;
    final insets = ShellInsets.of(context);
    final padding = _split(context)
        ? EdgeInsets.zero
        : EdgeInsets.only(
            left: insets.left - FmpSpace.s2,
            right: insets.right - FmpSpace.s2,
          );
    if (widget.tracks.isEmpty) {
      if (widget.problem case final problem?) {
        return [
          EmptyState(
            gap: 72,
            title: problem.text,
            action: switch (problem.onRetry) {
              final retry? => FmpButton(
                label: t.search.error.retry,
                onTap: retry,
                touchTarget: true,
              ),
              null => null,
            },
          ),
        ];
      }
      if (widget.own case final own?) {
        return widget.loading ? const [] : own.empty(context, padding);
      }
      if (!widget.loading) return const [];
      return [
        SliverPadding(
          padding: padding,
          sliver: SliverList.builder(
            itemCount: 8,
            itemBuilder: (_, i) => _SkeletonRow(at: i, touch: touch),
          ),
        ),
      ];
    }
    final searching = _query.text.trim().isNotEmpty;
    if (visible.isEmpty && _rows.isEmpty && widget.complete) {
      return [
        EmptyState(
          gap: 72,
          title: t.search.empty.title(query: _query.text.trim()),
          action: FmpButton(
            label: t.search.empty.startOver,
            onTap: () {
              _query.clear();
              _findFocus.requestFocus();
            },
            touchTarget: true,
          ),
        ),
      ];
    }
    final own = widget.own;
    return [
      SliverFadeTransition(
        opacity: _arrival,
        sliver: SliverPadding(
          padding: padding,
          sliver: SelectedRowSliver(
            selectedRow: _list.selectedRow,
            rowIn: (_) {
              final at = _list.anchor == null
                  ? -1
                  : _rows.indexWhere(
                      (row) => !row.leaving && row.key == _list.anchor,
                    );
              return at < 0 ? null : (top: at * extent, height: extent);
            },
            sliver: own == null
                ? SliverFixedExtentList.builder(
                    itemExtent: extent,
                    itemCount: visible.length,
                    itemBuilder: (context, i) =>
                        _row(_rows[i], extent, touch: touch),
                  )
                : ListenableBuilder(
                    listenable: Listenable.merge(_folds),
                    builder: (context, _) =>
                        _ownRows(extent, touch: touch, movable: _movable),
                  ),
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: _Footer(
          loading: !widget.complete && widget.loading,
          problem: widget.complete ? null : widget.problem,
          note: widget.complete && !searching ? widget.note : null,
        ),
      ),
    ];
  }

  /// 自己的歌單的列：拖得動，移除的收起來。
  Widget _ownRows(double extent, {required bool touch, required bool movable}) {
    final rows = _rows;
    // 有列正在收起來時不拖：放手的位置對不上。
    final drag = movable && _folds.isEmpty;
    return SliverReorderableList(
      itemCount: rows.length,
      itemExtentBuilder: (i, _) =>
          i < rows.length ? extent * rows[i].height : null,
      onReorderItem: _moveRow,
      proxyDecorator: (child, _, _) => DragWatch(
        onChanged: (dragging) {
          _reordering = dragging;
          if (dragging) return;
          WidgetsBinding.instance.addPostFrameCallback((_) => _dropFinished());
        },
        child: LiftedRow(child: child),
      ),
      itemBuilder: (context, i) {
        final row = rows[i];
        Widget child = _row(row, extent, touch: touch, drag: drag ? i : null);
        if (row.fold != null) {
          child = ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: extent,
              maxHeight: extent,
              child: Opacity(
                opacity: row.opacity,
                child: Inert(inert: row.leaving, child: child),
              ),
            ),
          );
        } else if (touch && drag && !_editing) {
          child = HoldToDragListener(index: i, child: child);
        }
        return KeyedSubtree(
          key: ValueKey((widget.id, row.key, row.leaving)),
          child: child,
        );
      },
    );
  }

  Widget _row(_Entry row, double extent, {required bool touch, int? drag}) =>
      TrackListRow<Object>(
        key: ValueKey((widget.id, row.key)),
        controller: _list,
        id: row.key,
        builder: (context, state) => TrackRow(
          track: row.track,
          rank: widget.ranked ? row.at + 1 : null,
          height: extent,
          authorColumnFrom: 900 + InterfaceScale.slackOf(context),
          showAccess: true,
          selected: state.selected && !_editing,
          checked: state.checked && !_editing,
          focused: state.focused,
          focusInset: true,
          selectedRow: state.selectedRow,
          onTap: _editing ? () => _list.toggle(row.key) : null,
          leading: _editing ? _PickCircle(on: state.selected) : null,
          trailing: !_editing
              ? null
              : drag == null
              ? const SizedBox(width: FmpSpace.s3)
              : ReorderableDragStartListener(
                  index: drag,
                  child: DragHandle(
                    label: context.t.playlist.dragHandle,
                    size: 44,
                  ),
                ),
          actions: _rowActions(row, drag),
          onMenu: touch
              ? (offset) => _showMenu([row.track], offset)
              : (offset) => _list.openMenu(row.key, offset),
          onSelect: ({required toggle, required range}) =>
              _list.click(row.key, toggle: toggle, range: range),
        ),
      );

  /// 滑鼠移上去時右邊的三顆：移除、拖動、更多。
  List<Widget> _rowActions(_Entry row, int? drag) {
    final own = widget.own;
    if (own == null) return const [];
    final t = context.t;
    return [
      PlainIconButton(
        icon: FmpIcons.close,
        tooltip: t.playlist.remove,
        size: TrackRow.actionSize,
        onTap: () => own.onRemove([row.track]),
      ),
      if (drag != null)
        ReorderableDragStartListener(
          index: drag,
          child: DragHandle(
            label: t.playlist.dragHandle,
            size: TrackRow.actionSize,
          ),
        )
      // 有列正在收起來時暫時拖不動：位置留著，旁邊兩顆不會跳。
      else if (_movable)
        const SizedBox(width: TrackRow.actionSize),
      Builder(
        builder: (context) => PlainIconButton(
          icon: FmpIcons.more,
          tooltip: t.queue.more,
          size: TrackRow.actionSize,
          onTap: () =>
              _list.openMenu(row.key, globalRectOf(context).bottomRight),
        ),
      ),
    ];
  }

  // ───── 頂列 ─────

  /// 返回鈕一直在；標頭捲走之後，名稱與播放鈕也留在最上面。
  List<Widget> _topBar(
    BuildContext context, {
    required bool phone,
    required bool touch,
  }) {
    final colors = context.fmpColors;
    final bar = ShellInsets.topBarOf(context);
    final now = ref.watch(sourceStateProvider(widget.id));
    final t = context.t;
    final size = touch ? 44.0 : 34.0;
    return [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: bar.top + bar.height + FmpSpace.s6,
        child: IgnorePointer(
          child: _WhenScrolled(
            scrolled: _scrolled,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    colors.bg,
                    colors.bg,
                    colors.bg.withValues(alpha: 0),
                  ],
                  stops: const [0, .7, 1],
                ),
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
        child: Row(
          spacing: FmpSpace.s3,
          children: [
            ShellTopBarArea(
              child: BackRoundButton(tooltip: t.playlist.back, onTap: _back),
            ),
            Expanded(
              child: IgnorePointer(
                child: _WhenScrolled(
                  scrolled: _scrolled,
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: phone ? 17 : 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0,
                      color: colors.label,
                    ),
                  ),
                ),
              ),
            ),
            if (widget.tracks.isNotEmpty && widget.playable)
              _WhenScrolled(
                scrolled: _scrolled,
                child: ShellTopBarArea(
                  child: _BarPlay(
                    playing: now == NowState.playing,
                    size: size,
                    tooltip: now == NowState.playing
                        ? t.nowPlaying.pause
                        : t.playlist.playAll,
                    onTap: widget.onPlay,
                  ),
                ),
              ),
          ],
        ),
      ),
    ];
  }
}

/// 「更多」裡的項目。
enum _More { find, sort, select, rename, delete }

/// 畫出來的一列。
class _Entry {
  _Entry(this.key, this.track, this.at);

  final Object key;
  final Track track;

  /// 歌單的第幾首；正在收起來的是原本的。
  final int at;

  /// 正在長回來或收起來（[leaving]）；null 是停著。
  AnimationController? fold;
  bool leaving = false;

  /// 現在多高，1 是整列。
  double get height {
    final t = fold?.value;
    if (t == null) return 1;
    final moved = FmpMotion.morphCurve.transform(t);
    return leaving ? 1 - moved : moved;
  }

  /// 收起來時先淡掉：220 毫秒裡的前 140。
  double get opacity {
    final t = fold?.value;
    if (t == null) return 1;
    return leaving ? 1 - math.min(1, t * 220 / 140) : t;
  }
}

/// 手機選好幾首時每一列前面的圓圈。
class _PickCircle extends StatelessWidget {
  const _PickCircle({required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    return Semantics(
      checked: on,
      child: AnimatedContainer(
        duration: FmpMotion.fast,
        width: 22,
        height: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? colors.accentFill : null,
          shape: BoxShape.circle,
          border: Border.all(
            color: on ? colors.accentFill : colors.label3,
            width: 1.5,
          ),
        ),
        child: on
            ? FmpIcon(FmpIcons.check, size: 14, color: colors.accentInk)
            : null,
      ),
    );
  }
}

/// 手機選好幾首時底部的動作列，與右邊反白的「完成」。
class _EditBar extends StatelessWidget {
  const _EditBar({
    super.key,
    required this.list,
    required this.removable,
    required this.onAction,
    required this.onDone,
  });

  final TrackListController<Object> list;
  final bool removable;
  final void Function(TrackAction action, Rect from) onAction;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => Row(
    spacing: FmpSpace.s3,
    children: [
      Expanded(
        child: ListenableBuilder(
          listenable: list,
          builder: (context, _) => PhoneSelectionBar(
            enabled: list.count > 0,
            removable: removable,
            onAction: onAction,
          ),
        ),
      ),
      ShellButton(
        onTap: onDone,
        label: context.t.playlist.done,
        focusRadius: 999,
        pressScale: FmpMotion.iconPressScale,
        builder: (context, _) => Container(
          width: 62,
          height: 62,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: context.fmpColors.accentFill,
            shape: BoxShape.circle,
          ),
          child: FmpIcon(
            FmpIcons.check,
            size: 24,
            color: context.fmpColors.accentInk,
          ),
        ),
      ),
    ],
  );
}

/// 改得了的名稱：滑鼠移上去、正在改時字的外圍亮起來，正在改時再加一圈框。
class _TitleGlow extends StatelessWidget {
  const _TitleGlow({
    required this.child,
    this.shown = true,
    this.editing = false,
  });

  final Widget child;
  final bool shown;
  final bool editing;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: -6,
          top: -6,
          right: -6,
          bottom: -6,
          child: AnimatedContainer(
            duration: FmpMotion.fast,
            decoration: BoxDecoration(
              color: Color.fromRGBO(
                255,
                255,
                255,
                !shown
                    ? 0
                    : dark
                    ? .14
                    : .5,
              ),
              borderRadius: BorderRadius.circular(12),
              border: editing
                  ? Border.all(color: context.fmpColors.label2, width: 1.5)
                  : null,
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// 標頭捲走之後才淡入，之前點不到、讀不到。
class _WhenScrolled extends StatelessWidget {
  const _WhenScrolled({required this.scrolled, required this.child});

  final ValueNotifier<bool> scrolled;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: scrolled,
    child: child,
    builder: (context, scrolled, child) => PreservedFade(
      opacity: scrolled ? 1 : 0,
      duration: FmpMotion.fast,
      child: Inert(inert: !scrolled, child: child!),
    ),
  );
}

/// 頂列反白的播放鈕。
class _BarPlay extends StatelessWidget {
  const _BarPlay({
    required this.playing,
    required this.size,
    required this.tooltip,
    required this.onTap,
  });

  final bool playing;
  final double size;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ShellButton(
    onTap: onTap,
    tooltip: tooltip,
    label: tooltip,
    focusRadius: 999,
    pressScale: FmpMotion.iconPressScale,
    builder: (context, _) => Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.fmpColors.accentFill,
        shape: BoxShape.circle,
      ),
      child: FmpIcon(
        playing ? FmpIcons.pause : FmpIcons.play,
        size: 18,
        color: context.fmpColors.accentInk,
      ),
    ),
  );
}

/// 一句話和「重試」，靠左排在一行。
class _ProblemLine extends StatelessWidget {
  const _ProblemLine(this.problem);

  final PlaylistProblem problem;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    spacing: FmpSpace.s2,
    children: [
      Flexible(
        child: Text(
          problem.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            letterSpacing: 0,
            color: context.fmpColors.label2,
          ),
        ),
      ),
      if (problem.onRetry case final retry?)
        FmpButton(
          label: context.t.search.error.retry,
          size: FmpButtonSize.small,
          onTap: retry,
          touchTarget: true,
        ),
    ],
  );
}

/// 清單後面：還在讀、後面的讀不到，或只列出一部分。
class _Footer extends StatelessWidget {
  const _Footer({required this.loading, this.problem, this.note});

  final bool loading;
  final PlaylistProblem? problem;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final Widget child;
    if (problem case final problem?) {
      child = Center(child: IntrinsicWidth(child: _ProblemLine(problem)));
    } else if (loading) {
      child = Center(child: LoadingRing(size: 20, color: colors.label2));
    } else if (note case final note?) {
      child = Text(
        note,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, letterSpacing: 0, color: colors.label2),
      );
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: FmpSpace.s6,
        vertical: FmpSpace.s4,
      ),
      child: child,
    );
  }
}

/// 第一頁還沒回來時的一列灰塊，位置同 [TrackRow]。
class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow({required this.at, required this.touch});

  final int at;
  final bool touch;

  static const _widths = [.42, .30, .50, .36, .46];

  @override
  Widget build(BuildContext context) {
    final color = context.fmpColors.fill;
    final width = _widths[at % _widths.length];
    final cover = TrackRow.coverOf(touch: touch);
    Widget block(double height, double factor) => FractionallySizedBox(
      widthFactor: math.min(1, factor * (touch ? 1.5 : 1)),
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(6),
        ),
      ),
    );
    return Container(
      height: touch ? TrackRow.touchHeight : TrackRow.height66,
      padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s2),
      child: Row(
        children: [
          Container(
            width: cover,
            height: cover,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(
                context.fmpMetrics.radii.thumbnail,
              ),
            ),
          ),
          const SizedBox(width: FmpSpace.s3),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: FmpSpace.s2,
              children: [block(12, width), block(10, width * .5)],
            ),
          ),
        ],
      ),
    );
  }
}

/// 排好之後告訴外面 [child] 有多高。
class _Measured extends StatelessWidget {
  const _Measured({required this.onHeight, required this.child});

  final ValueChanged<double> onHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) onHeight(context.size?.height ?? 0);
    });
    return child;
  }
}
