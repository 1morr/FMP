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
import 'package:fmp/ui/common/cover_shelf.dart' show sideSeeThroughProvider;
import 'package:fmp/ui/common/empty_state.dart';
import 'package:fmp/ui/common/fmp_button.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/common/inert.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/common/table_focus.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/common/track_list.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/playlist/playlist_header.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// 讀不到歌時頁面上寫的一句話，與「重試」；再試也沒有用時是 null。
typedef PlaylistProblem = ({String text, VoidCallback? onRetry});

/// 歌單頁（決定 0172）：有色的標頭、播放、找歌、排序與歌。音源的公開歌單與自己的
/// 歌單是同一頁，差別由給的東西決定：自己的歌單把「加歌」放 [actions]、把移除與
/// 拖動放 [rowActions]，標題點得了就給 [onRename]。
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
    this.onRename,
    this.actions = const [],
    this.rowActions,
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

  final VoidCallback? onRename;
  final List<Widget> actions;

  /// 滑鼠移上去時列右邊的按鈕，給它是第幾首（歌單的順序）。
  final List<Widget> Function(int index)? rowActions;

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
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  final _query = TextEditingController();
  final _findFocus = FocusNode(debugLabel: 'find in playlist');
  final _pageFocus = FocusNode(
    debugLabel: 'playlist page',
    skipTraversal: true,
  );
  final _scrolled = ValueNotifier(false);
  late final _side = ref.read(sideSeeThroughProvider.notifier);

  /// 每一列認歌單裡的位置：同一首可以放兩次。
  late final TrackListController<int> _list = TrackListController(
    debugLabel: 'playlist',
    onPlay: (at) => unawaited(tapTrack(context, ref, widget.tracks[at])),
    onMenu: (keys, at) =>
        unawaited(showTrackActions(context, ref, _tracksOf(keys), at: at)),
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

  /// 上次算過的順序與它的依據。
  List<int> _shown = const [];
  (List<Track>, String, PlaylistSort)? _shownFor;

  @override
  void initState() {
    super.initState();
    _arrival;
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
      _arrival.value = 0;
      if (widget.tracks.isNotEmpty) unawaited(_arrival.forward());
    } else if (old.tracks.isEmpty && widget.tracks.isNotEmpty) {
      unawaited(_arrival.forward());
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
    scheduleMicrotask(() => side.mark(this, under: false));
    _scroll.dispose();
    _query.dispose();
    _findFocus.dispose();
    _pageFocus.dispose();
    _scrolled.dispose();
    _arrival.dispose();
    _list.dispose();
    super.dispose();
  }

  List<Track> _tracksOf(List<int> keys) => [
    for (final at in keys) widget.tracks[at],
  ];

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
    final basis = (widget.tracks, query, sort);
    if (basis == _shownFor) return _shown;
    _shownFor = basis;
    final tracks = widget.tracks;
    _shown = sort.order(tracks, [
      for (var i = 0; i < tracks.length; i++)
        if (query.isEmpty ||
            '${tracks[i].title} ${tracks[i].author}'.toLowerCase().contains(
              query,
            ))
          i,
    ]);
    _list.order = _shown;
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

  /// 手機的「更多」：找歌與排序收在裡面。
  Future<void> _more(BuildContext button, PlaylistSort now) async {
    final box = button.findRenderObject()! as RenderBox;
    final corner = box.localToGlobal(box.size.bottomRight(Offset.zero));
    final t = context.t.playlist;
    final find = await showGlassMenu<bool>(
      context: context,
      at: corner - Offset(glassMenuWidth(touch: true), -FmpSpace.s1),
      origin: corner,
      entries: [
        GlassMenuItem(value: true, label: t.find, icon: FmpIcons.search),
        GlassMenuItem(
          value: false,
          label: t.sort.label(sort: _sortName(context.t, now)),
          icon: FmpIcons.sort,
        ),
      ],
    );
    if (find == null || !mounted) return;
    if (find) {
      setState(() => _finding = true);
      _findFocus.requestFocus();
    } else if (button.mounted) {
      await _chooseSort(button, now);
    }
  }

  void _back() {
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
    final visible = _visible(sort);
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
        SliverToBoxAdapter(child: _filters(insets, split: split)),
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
        onAction: (action, keys) =>
            unawaited(trackActionRunner(context, ref)(action, _tracksOf(keys))),
        child: FocusTraversalGroup(child: list),
      );
    }
    return CallbackShortcuts(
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
            ],
          ),
        ),
      ),
    );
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
                  if (widget.tracks.isNotEmpty || widget.loading)
                    Row(
                      spacing: FmpSpace.s2,
                      children: [
                        Expanded(
                          child: Row(
                            spacing: FmpSpace.s2,
                            children: [
                              // 字放得很大時按鈕先縮，不擠出去。
                              ..._playButtons(context)
                                  .map((b) => Flexible(child: b)),
                              ...widget.actions,
                            ],
                          ),
                        ),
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
        if (widget.tracks.isNotEmpty || widget.loading)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: FmpSpace.s2,
            children: [
              ..._playButtons(context).map((b) => Flexible(child: b)),
              ...widget.actions,
              if (widget.listTools)
                PlaylistRoundButton(
                  icon: FmpIcons.more,
                  tooltip: context.t.playlist.more,
                  onTap: (button) => unawaited(_more(button, sort)),
                ),
            ],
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
          if (widget.tracks.isNotEmpty || widget.loading)
            Wrap(
              spacing: FmpSpace.s2,
              runSpacing: FmpSpace.s2,
              children: [
                ..._playButtons(context),
                ...widget.actions,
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

  Widget _title(BuildContext context, {bool centered = false}) {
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
          style: TextStyle(
            fontSize: centered ? 22 : 29,
            height: centered ? 27 / 22 : 35 / 29,
            fontWeight: FontWeight.w700,
            letterSpacing: 0,
            color: context.fmpColors.label,
          ),
        ),
      ),
    );
    return Semantics(
      header: true,
      child: widget.onRename == null
          ? title
          : GestureDetector(onTap: widget.onRename, child: title),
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
  Widget _filters(EdgeInsets insets, {required bool split}) {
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
              child: Row(spacing: FmpSpace.s2, children: widget.filters),
            )
          : Padding(
              padding: sides,
              child: Wrap(
                spacing: FmpSpace.s2,
                runSpacing: FmpSpace.s2,
                children: widget.filters,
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
    if (visible.isEmpty && widget.complete) {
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
                  : _shown.indexOf(_list.anchor!);
              return at < 0 ? null : (top: at * extent, height: extent);
            },
            sliver: SliverFixedExtentList.builder(
              itemExtent: extent,
              itemCount: visible.length,
              itemBuilder: (context, i) =>
                  _row(visible[i], extent, touch: touch),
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

  Widget _row(int at, double extent, {required bool touch}) => TrackListRow(
    key: ValueKey((widget.id, at)),
    controller: _list,
    id: at,
    builder: (context, state) => TrackRow(
      track: widget.tracks[at],
      rank: widget.ranked ? at + 1 : null,
      height: extent,
      authorColumnFrom: 900 + InterfaceScale.slackOf(context),
      showAccess: true,
      selected: state.selected,
      focused: state.focused,
      focusInset: true,
      selectedRow: state.selectedRow,
      actions: widget.rowActions?.call(at) ?? const [],
      onMenu: touch ? null : (offset) => _list.openMenu(at, offset),
      onSelect: ({required toggle, required range}) =>
          _list.click(at, toggle: toggle, range: range),
    ),
  );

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
