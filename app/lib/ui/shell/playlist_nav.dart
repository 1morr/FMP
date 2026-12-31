import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/library/library_view.dart';
import 'package:fmp/ui/common/drag_row.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/name_field.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/one_tab_stop.dart';
import 'package:fmp/ui/playlist/edit_playlist.dart';
import 'package:fmp/ui/playlist/playlist_cover.dart';
import 'package:fmp/ui/playlist/playlist_menu.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 側欄裡自己的歌單（決定 0172）：標題與「＋」固定，歌單自己捲。順序和音樂庫一樣；照
/// 自己的順序排時才拖得動。點了進去，不會動到正在播的歌。一張都沒有時整段不出現。
///
/// [PlaylistNav.rail] 是中寬度的細欄：只有封面，「＋」到音樂庫去建（[onCreate]）。
class PlaylistNav extends ConsumerStatefulWidget {
  const PlaylistNav({super.key, required this.current, required this.touch})
    : rail = false,
      onCreate = null;

  const PlaylistNav.rail({
    super.key,
    required this.current,
    required this.touch,
    required VoidCallback this.onCreate,
  }) : rail = true;

  /// 正開著的那一張。
  final LocalPlaylistRef? current;
  final bool touch;
  final bool rail;
  final VoidCallback? onCreate;

  @override
  ConsumerState<PlaylistNav> createState() => _PlaylistNavState();
}

class _PlaylistNavState extends ConsumerState<PlaylistNav> {
  final _scroll = ScrollController();

  final _stops = OneTabStopController();

  /// 裡面是「＋」自己的焦點。
  final _add = FocusNode(
    debugLabel: 'new playlist in the side bar',
    canRequestFocus: false,
    skipTraversal: true,
  );

  bool _creating = false;
  LocalPlaylistRef? _renaming;

  double get _extent => widget.rail
      ? 52
      : widget.touch
      ? 44
      : 40;

  @override
  void dispose() {
    _scroll.dispose();
    _add.dispose();
    super.dispose();
  }

  void _startCreating() {
    if (widget.onCreate case final create?) return create();
    setState(() => _creating = true);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _create(String? name) async {
    final stay = !NameField.leftForAnother;
    final edits = PlaylistEdits.of(context);
    final made = name == null ? null : await edits.create(name);
    if (!mounted) return;
    setState(() => _creating = false);
    if (!stay) return;
    if (made != null) return _focus(made);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _add.traversalDescendants.firstOrNull?.requestFocus();
    });
  }

  Future<void> _rename(LocalPlaylist playlist, String? name) async {
    final stay = !NameField.leftForAnother;
    setState(() => _renaming = null);
    await PlaylistEdits.of(context).rename(playlist, name);
    if (mounted && stay) _focus(playlist.ref);
  }

  void _focus(LocalPlaylistRef playlist) {
    // 照名稱排時會換位置，畫好才知道是第幾張。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final all = ref.read(sortedPlaylistsProvider) ?? const [];
      _stops.focus(all.indexWhere((p) => p.ref == playlist));
    });
  }

  /// 清單變了，焦點跟著原本那一張：[SliverReorderableList] 的列換了位置就會重建。
  void _follow(List<LocalPlaylist>? before, List<LocalPlaylist>? after) {
    final at = _stops.focused;
    if (at == null || _renaming != null) return;
    final playlist = before?.elementAtOrNull(at)?.ref;
    if (playlist == null || after?.elementAtOrNull(at)?.ref == playlist) return;
    _focus(playlist);
  }

  void _move(List<LocalPlaylist> all, int from, int to) {
    if (to < 0 || to >= all.length || from == to) return;
    final refs = [for (final playlist in all) playlist.ref];
    final moved = refs.removeAt(from);
    refs.insert(to, moved);
    unawaited(
      PlaylistEdits.of(context).move(moved, to == 0 ? null : refs[to - 1]),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<List<LocalPlaylist>?>(sortedPlaylistsProvider, _follow);
    final all = ref.watch(sortedPlaylistsProvider) ?? const <LocalPlaylist>[];
    return PreservedSwitcher(
      fit: StackFit.expand,
      child: all.isEmpty && !_creating
          ? null
          : KeyedSubtree(
              key: const ValueKey('playlists'),
              child: _section(context, all),
            ),
    );
  }

  Widget _section(BuildContext context, List<LocalPlaylist> all) {
    final t = context.t.shell.library;
    final rail = widget.rail;
    final add = Focus.withExternalFocusNode(
      focusNode: _add,
      includeSemantics: false,
      child: PlainIconButton(
        icon: FmpIcons.plus,
        tooltip: t.create,
        size: widget.touch
            ? 44
            : rail
            ? 40
            : 28,
        focusable: true,
        onTap: _startCreating,
      ),
    );
    final own = ref.watch(librarySortProvider) == LibrarySort.own;
    final list = OneTabStop(
      controller: _stops,
      columns: 1,
      count: all.length,
      onFar: (i) {
        final position = _scroll.position;
        position.jumpTo(
          (i * _extent).clamp(0, position.maxScrollExtent).toDouble(),
        );
      },
      builder: (context, item) => CustomScrollView(
        controller: _scroll,
        slivers: [
          if (_creating)
            SliverToBoxAdapter(
              child: SizedBox(
                height: _extent,
                child: _naming(
                  null,
                  NameField(
                    hint: t.nameHint,
                    onGlass: true,
                    onDone: (name) => unawaited(_create(name)),
                  ),
                ),
              ),
            ),
          SliverReorderableList(
            itemExtent: _extent,
            itemCount: all.length,
            onReorderItem: (from, to) => _move(all, from, to),
            proxyDecorator: (child, _, _) => LiftedRow(child: child),
            itemBuilder: (context, i) {
              final playlist = all[i];
              final Widget row;
              if (_renaming == playlist.ref) {
                row = _naming(
                  playlist.coverUrl,
                  NameField(
                    hint: t.nameHint,
                    initial: playlist.name,
                    onGlass: true,
                    onDone: (name) => unawaited(_rename(playlist, name)),
                  ),
                );
              } else {
                row = CallbackShortcuts(
                  bindings: {
                    if (own) ...{
                      const SingleActivator(
                        LogicalKeyboardKey.arrowUp,
                        alt: true,
                      ): () =>
                          _move(all, i, i - 1),
                      const SingleActivator(
                        LogicalKeyboardKey.arrowDown,
                        alt: true,
                      ): () =>
                          _move(all, i, i + 1),
                    },
                  },
                  child: _NavRow(
                    playlist: playlist,
                    selected: playlist.ref == widget.current,
                    rail: rail,
                    onMenu: (at) => unawaited(
                      showPlaylistMenu(
                        context,
                        ref,
                        playlist,
                        at: at,
                        // 細欄放不下字：打開那一頁改標題。
                        onRename: () => rail
                            ? openLocalPlaylist(
                                this.context,
                                playlist.ref,
                                rename: true,
                              )
                            : setState(() => _renaming = playlist.ref),
                      ),
                    ),
                  ),
                );
              }
              final placed = item(i, row);
              return KeyedSubtree(
                key: ValueKey(playlist.ref),
                child: !own
                    ? placed
                    : widget.touch
                    ? HoldToDragListener(index: i, child: placed)
                    : _MouseDragListener(index: i, child: placed),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: FmpSpace.s4)),
        ],
      ),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: t.playlists,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: rail
                ? const EdgeInsets.only(top: FmpSpace.s3)
                : const EdgeInsets.only(top: FmpSpace.s4, left: FmpSpace.s2),
            child: rail
                ? Center(child: add)
                : Row(
                    children: [
                      Expanded(
                        child: ExcludeSemantics(
                          child: Text(
                            t.playlists,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0,
                              color: context.fmpColors.glassInk2,
                            ),
                          ),
                        ),
                      ),
                      add,
                    ],
                  ),
          ),
          Expanded(
            child: _FadingEdges(controller: _scroll, child: list),
          ),
        ],
      ),
    );
  }

  Widget _naming(String? coverUrl, Widget field) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s2),
    child: Row(
      spacing: FmpSpace.s1,
      children: [
        SmallPlaylistCover(url: coverUrl, size: 28),
        Expanded(child: field),
      ],
    ),
  );
}

/// 側欄的一張歌單。
class _NavRow extends ConsumerWidget {
  const _NavRow({
    required this.playlist,
    required this.selected,
    required this.rail,
    required this.onMenu,
  });

  final LocalPlaylist playlist;
  final bool selected;
  final bool rail;
  final void Function(Offset at) onMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.fmpColors;
    final now = ref.watch(sourceStateProvider(playlist.ref));
    final size = rail ? 40.0 : 28.0;
    final radius = rail ? 8.0 : 6.0;
    final cover = Stack(
      children: [
        SmallPlaylistCover(url: playlist.coverUrl, size: size, radius: radius),
        PreservedFade(
          opacity: now == null ? 0 : 1,
          duration: FmpMotion.fast,
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0x8C000000),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Theme(
              data: Theme.of(context).copyWith(
                extensions: [
                  FmpColors.of(Brightness.dark),
                  context.fmpText,
                  context.fmpMetrics,
                ],
              ),
              child: switch (now) {
                null => const SizedBox.shrink(),
                NowState.loading => const LoadingRing(
                  size: 14,
                  color: Color(0xFFFFFFFF),
                ),
                _ => Equalizer(
                  playing: now == NowState.playing,
                  label: context.t.queue.nowPlaying,
                ),
              },
            ),
          ),
        ),
      ],
    );
    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapUp: (details) => onMenu(details.globalPosition),
      child: ShellButton(
        onTap: () => openLocalPlaylist(context, playlist.ref),
        selected: selected,
        tooltip: playlist.name,
        label: playlist.name,
        focusRadius: 8,
        focusInset: true,
        builder: (context, hovered) => AnimatedContainer(
          duration: FmpMotion.fast,
          alignment: rail ? Alignment.center : null,
          padding: rail
              ? null
              : const EdgeInsets.symmetric(horizontal: FmpSpace.s2),
          decoration: BoxDecoration(
            color: selected
                ? colors.glassPress
                : hovered
                ? colors.glassInk.withValues(alpha: .07)
                : null,
            borderRadius: BorderRadius.circular(rail ? 12 : 8),
          ),
          child: rail
              ? cover
              : Row(
                  spacing: FmpSpace.s3,
                  children: [
                    cover,
                    Expanded(
                      child: ExcludeSemantics(
                        child: Text(
                          playlist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            letterSpacing: 0,
                            fontWeight: selected || now != null
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: colors.glassInk,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// 還捲得動的那一邊淡出：上緣 20、下緣 28。
class _FadingEdges extends StatefulWidget {
  const _FadingEdges({required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  State<_FadingEdges> createState() => _FadingEdgesState();
}

class _FadingEdgesState extends State<_FadingEdges> {
  bool _above = false;
  bool _below = false;

  void _look() {
    if (!mounted || !widget.controller.hasClients) return;
    final position = widget.controller.position;
    if (!position.hasContentDimensions) return;
    final above = position.extentBefore > 4;
    final below = position.extentAfter > 4;
    if (above != _above || below != _below) {
      setState(() {
        _above = above;
        _below = below;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_look);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_look);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _look());
          return false;
        },
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) {
            const on = Color(0xFF000000);
            const off = Color(0x00000000);
            final height = bounds.height < 1 ? 1.0 : bounds.height;
            return LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [_above ? off : on, on, on, _below ? off : on],
              stops: [
                0,
                (20 / height).clamp(0, .5),
                (1 - 28 / height).clamp(.5, 1),
                1,
              ],
            ).createShader(bounds);
          },
          child: widget.child,
        ),
      );
}

/// 滑鼠按住移動超過 5 才拿起來，手抖一下還是點擊。
class _MouseDragListener extends ReorderableDragStartListener {
  const _MouseDragListener({required super.index, required super.child});

  @override
  MultiDragGestureRecognizer createRecognizer() =>
      _MouseDragRecognizer(debugOwner: this);
}

class _MouseDragRecognizer extends MultiDragGestureRecognizer {
  _MouseDragRecognizer({super.debugOwner})
    : super(supportedDevices: const {PointerDeviceKind.mouse});

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _MouseDragState(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'mouse drag';
}

class _MouseDragState extends MultiDragPointerState {
  _MouseDragState(super.initialPosition, super.kind, super.gestureSettings);

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance > 5) resolve(GestureDisposition.accepted);
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) =>
      starter(initialPosition);
}
