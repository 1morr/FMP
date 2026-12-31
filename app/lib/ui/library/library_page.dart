import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/library_view.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/cover_hero.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:fmp/ui/common/empty_state.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/fmp_button.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/name_field.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/one_tab_stop.dart';
import 'package:fmp/ui/playlist/edit_playlist.dart';
import 'package:fmp/ui/playlist/playlist_cover.dart';
import 'package:fmp/ui/playlist/playlist_header.dart';
import 'package:fmp/ui/playlist/playlist_menu.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 要音樂庫開始打新歌單的名字（中寬度細欄的「＋」）。按下時音樂庫可能還沒建出來，所以
/// 是一個待辦，音樂庫接手並清掉它。
final createPlaylistRequestProvider =
    NotifierProvider<CreatePlaylistRequest, bool>(CreatePlaylistRequest.new);

class CreatePlaylistRequest extends Notifier<bool> {
  @override
  bool build() => false;

  void request() => state = true;

  void consume() => state = false;
}

/// 音樂庫（決定 0172）：自己的歌單，封面牆或清單，三種排法，可以找。「建立歌單」在第
/// 一格就地打名字，建好就打開它。一張都沒有時是疊起來的封面（決定 0150）。
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  final _query = TextEditingController();
  final _findFocus = FocusNode(debugLabel: 'find playlist');
  final _name = GlobalKey<NameFieldState>();
  final _stops = OneTabStopController();

  /// 換排法或樣子時清單重新淡入。
  late final _arrival = AnimationController(
    vsync: this,
    duration: FmpMotion.mid,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );

  bool _creating = false;
  LocalPlaylistRef? _renaming;

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _arrival.dispose();
    _scroll.dispose();
    _query.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  void _startCreating() {
    _query.clear();
    setState(() => _creating = true);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _create(String? name) async {
    if (name == null) {
      setState(() => _creating = false);
      return;
    }
    final made = await PlaylistEdits.of(context).create(name);
    if (!mounted) return;
    setState(() => _creating = false);
    if (made == null) return;
    // 等新的那一格畫出來，封面才有地方飛。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openLocalPlaylist(context, made);
    });
  }

  Future<void> _rename(LocalPlaylist playlist, String? name) async {
    final stay = !NameField.leftForAnother;
    setState(() => _renaming = null);
    await PlaylistEdits.of(context).rename(playlist, name);
    if (!mounted || !stay) return;
    // 照名稱排時會換位置，畫好才知道是第幾張。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final all = ref.read(sortedPlaylistsProvider) ?? const [];
      _stops.focus(_found(all).indexWhere((p) => p.ref == playlist.ref));
    });
  }

  List<LocalPlaylist> _found(List<LocalPlaylist> all) {
    final query = _query.text.trim().toLowerCase();
    return [
      for (final playlist in all)
        if (query.isEmpty || playlist.name.toLowerCase().contains(query))
          playlist,
    ];
  }

  void _menu(LocalPlaylist playlist, Offset at) => unawaited(
    showPlaylistMenu(
      context,
      ref,
      playlist,
      at: at,
      onRename: () => setState(() => _renaming = playlist.ref),
    ),
  );

  static String _sortName(Translations t, LibrarySort sort) => switch (sort) {
    LibrarySort.own => t.shell.library.sort.own,
    LibrarySort.recent => t.shell.library.sort.recent,
    LibrarySort.name => t.shell.library.sort.name,
  };

  Future<void> _chooseSort(BuildContext button, LibrarySort now) async {
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    final touch = FormFactor.of(context).density == Density.touch;
    final box = globalRectOf(button);
    final t = context.t;
    final chosen = await showGlassMenu<LibrarySort>(
      context: context,
      at: phone
          ? box.bottomLeft + const Offset(0, FmpSpace.s1)
          : box.bottomRight -
                Offset(glassMenuWidth(touch: touch), -FmpSpace.s1),
      origin: phone ? box.bottomLeft : box.bottomRight,
      entries: [
        for (final sort in LibrarySort.values)
          GlassMenuItem(
            value: sort,
            label: _sortName(t, sort),
            checked: sort == now,
          ),
      ],
    );
    if (chosen == null || chosen == now || !mounted) return;
    unawaited(ref.read(librarySortProvider.notifier).set(chosen));
    unawaited(_arrival.forward(from: 0));
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(createPlaylistRequestProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !ref.read(createPlaylistRequestProvider)) return;
        ref.read(createPlaylistRequestProvider.notifier).consume();
        _startCreating();
      });
    }
    final insets = ShellInsets.of(context);
    final all = ref.watch(sortedPlaylistsProvider);
    return NotificationListener<FocusMovedNotification>(
      onNotification: (moved) {
        revealInPage(moved.target);
        return true;
      },
      child: LayoutBuilder(
        builder: (context, box) => CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverPadding(
              padding: insets.copyWith(bottom: 0),
              sliver: SliverToBoxAdapter(
                child: _heading(context, buttons: all?.isNotEmpty ?? false),
              ),
            ),
            if (all == null)
              const SliverToBoxAdapter()
            else if (all.isEmpty)
              _empty(context)
            else
              ..._playlists(context, all, box.maxWidth - insets.horizontal),
            SliverToBoxAdapter(child: SizedBox(height: insets.bottom)),
          ],
        ),
      ),
    );
  }

  Widget _heading(BuildContext context, {required bool buttons}) {
    final t = context.t;
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(t.shell.nav.library, style: context.fmpText.large),
          ),
        ),
        if (buttons)
          if (phone)
            _RoundCreate(label: t.shell.library.create, onTap: _startCreating)
          else
            FmpButton(
              label: t.shell.library.create,
              icon: FmpIcons.plus,
              variant: FmpButtonVariant.primary,
              height: 34,
              touchTarget: true,
              onTap: _startCreating,
            ),
      ],
    );
  }

  // ───── 有歌單 ─────

  List<Widget> _playlists(
    BuildContext context,
    List<LocalPlaylist> all,
    double width,
  ) {
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    final touch = FormFactor.of(context).density == Density.touch;
    final insets = ShellInsets.of(context);
    final sides = EdgeInsets.only(left: insets.left, right: insets.right);
    final layout = ref.watch(libraryLayoutProvider(phone));
    final shown = _found(all);
    final tools = SliverPadding(
      padding: sides.copyWith(top: FmpSpace.s4, bottom: FmpSpace.s4),
      sliver: SliverToBoxAdapter(
        child: _tools(context, layout, width, phone: phone),
      ),
    );
    if (shown.isEmpty && !_creating) {
      return [
        tools,
        EmptyState(
          gap: 72 - FmpSpace.s4,
          title: context.t.search.empty.title(query: _query.text.trim()),
          action: FmpButton(
            label: context.t.search.empty.startOver,
            touchTarget: true,
            onTap: () {
              _query.clear();
              _findFocus.requestFocus();
            },
          ),
        ),
      ];
    }
    final wall = layout == LibraryLayout.wall;
    final gap = phone ? FmpSpace.s3 : FmpSpace.s4;
    final steady = width - InterfaceScale.slackOf(context);
    final columns = !wall
        ? 1
        : phone
        ? 2
        : math.max(
            2,
            ((steady + gap) / ((steady >= 1100 ? 184 : 148) + gap)).floor(),
          );
    final size = (width - gap * (columns - 1)) / columns;
    final extent = wall
        ? CoverCard.heightOf(
            size,
            textScaler: MediaQuery.textScalerOf(context),
            touch: touch,
          )
        : _ListRow.heightOf(touch: touch);
    final spacing = !wall
        ? 0.0
        : phone
        ? FmpSpace.s5
        : FmpSpace.s6;
    final extra = _creating ? 1 : 0;
    return [
      tools,
      SliverFadeTransition(
        opacity: _arrival,
        sliver: SliverPadding(
          // 清單的列底往外 8，封面和標題對齊。
          padding: wall
              ? sides
              : EdgeInsets.only(
                  left: insets.left - FmpSpace.s2,
                  right: insets.right - FmpSpace.s2,
                ),
          sliver: OneTabStop(
            controller: _stops,
            count: shown.length,
            columns: columns,
            onFar: (i) => _scroll.jumpTo(
              (_scroll.position.maxScrollExtent *
                      (i ~/ columns) /
                      math.max(1, (shown.length - 1) ~/ columns))
                  .clamp(0, _scroll.position.maxScrollExtent)
                  .toDouble(),
            ),
            builder: (context, item) => SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: wall ? gap : 0,
                mainAxisSpacing: spacing,
                mainAxisExtent: extent,
              ),
              itemCount: shown.length + extra,
              itemBuilder: (context, i) {
                if (i < extra) return _newOne(context, size, wall: wall);
                final playlist = shown[i - extra];
                return item(
                  i - extra,
                  KeyedSubtree(
                    key: ValueKey(playlist.ref),
                    child: wall
                        ? _card(context, playlist, size)
                        : _ListRow(
                            playlist: playlist,
                            nameField: _nameFieldOf(playlist),
                            onMenu: (at) => _menu(playlist, at),
                          ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ];
  }

  Widget _tools(
    BuildContext context,
    LibraryLayout layout,
    double width, {
    required bool phone,
  }) {
    final t = context.t.shell.library;
    final touch = FormFactor.of(context).density == Density.touch;
    final sort = ref.watch(librarySortProvider);
    final wall = layout == LibraryLayout.wall;
    final button = PlaylistRoundButton.sizeOf(touch: touch, onPage: true);
    return Row(
      spacing: FmpSpace.s2,
      children: [
        if (!phone) const Spacer(),
        PlaylistRoundButton(
          onPage: true,
          icon: FmpIcons.sort,
          tooltip: t.sort.label(sort: _sortName(context.t, sort)),
          onTap: (button) => unawaited(_chooseSort(button, sort)),
        ),
        if (phone) const Spacer(),
        PlaylistRoundButton(
          onPage: true,
          icon: wall ? FmpIcons.rows : FmpIcons.grid,
          tooltip: wall ? t.showList : t.showWall,
          onTap: (_) {
            unawaited(
              ref
                  .read(libraryLayoutProvider(phone).notifier)
                  .set(wall ? LibraryLayout.list : LibraryLayout.wall),
            );
            unawaited(_arrival.forward(from: 0));
          },
        ),
        PlaylistFindField(
          onPage: true,
          // 手機展開時佔滿剩下的寬。
          openWidth: phone ? width - 2 * button - 3 * FmpSpace.s2 : 220,
          controller: _query,
          focusNode: _findFocus,
          hint: t.find,
          clearLabel: context.t.playlist.clearFind,
        ),
      ],
    );
  }

  Widget? _nameFieldOf(LocalPlaylist playlist) => _renaming != playlist.ref
      ? null
      : NameField(
          hint: context.t.shell.library.nameHint,
          initial: playlist.name,
          onDone: (name) => unawaited(_rename(playlist, name)),
        );

  Widget _card(BuildContext context, LocalPlaylist playlist, double size) =>
      CoverCard.playlist(
        size: size,
        coverUrl: playlist.coverLargeUrl ?? playlist.coverUrl,
        title: playlist.name,
        detail: context.t.playlist.count(n: playlist.trackCount),
        source: playlist.ref,
        heroTag: PlaylistCoverTag(playlist.ref),
        nameField: _nameFieldOf(playlist),
        onOpen: () => openLocalPlaylist(context, playlist.ref),
        onPlay: playlist.trackCount == 0
            ? null
            : () => playOrPauseLocal(ref, playlist.ref),
        onMenu: (at) => _menu(playlist, at),
      );

  /// 第一格：灰的封面加上打名字的欄位。
  Widget _newOne(BuildContext context, double size, {required bool wall}) {
    final touch = FormFactor.of(context).density == Density.touch;
    final field = NameField(
      hint: context.t.shell.library.nameHint,
      onDone: (name) => unawaited(_create(name)),
    );
    if (wall) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SmallPlaylistCover(
            url: null,
            size: size,
            radius: CoverCard.radius,
            glyph: 36,
          ),
          const SizedBox(height: FmpSpace.s2),
          field,
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s2),
      child: Row(
        spacing: FmpSpace.s3,
        children: [
          SmallPlaylistCover(
            url: null,
            size: _ListRow.coverOf(touch: touch),
            radius: 7,
          ),
          Expanded(child: field),
        ],
      ),
    );
  }

  // ───── 還沒有歌單 ─────

  Widget _empty(BuildContext context) {
    final recent = ref.watch(playHistoryProvider);
    final touch = FormFactor.of(context).density == Density.touch;
    final t = context.t.shell.library;
    final motion = FmpMotion.selection(context);
    return EmptyState(
      gap: touch ? 96 : 120,
      // 疊起來的是最近聽的三張封面；聽過的不到三首時是灰色的卡片。
      picture: TweenAnimationBuilder<double>(
        tween: Tween(end: _creating ? 1 : 0),
        duration: motion.duration,
        curve: FmpMotion.morphCurve,
        builder: (context, pulled, _) => PreservedSwitcher(
          child: recent.length < 3
              ? _StackedCards(pulled: pulled)
              : _StackedCards(
                  key: const ValueKey('covers'),
                  tracks: recent.take(3).toList(),
                  pulled: pulled,
                ),
        ),
      ),
      title: t.empty,
      action: _creating
          ? _EmptyName(
              nameKey: _name,
              hint: t.nameHint,
              confirm: t.confirmName,
              onDone: (name) => unawaited(_create(name)),
            )
          : FmpButton(
              label: t.create,
              icon: FmpIcons.plus,
              variant: FmpButtonVariant.primary,
              height: touch ? 44 : 34,
              onTap: _startCreating,
            ),
    );
  }
}

/// 還沒有歌單時按了「建立歌單」：按鈕變寬成打名字的欄位。
class _EmptyName extends StatelessWidget {
  const _EmptyName({
    required this.nameKey,
    required this.hint,
    required this.confirm,
    required this.onDone,
  });

  final GlobalKey<NameFieldState> nameKey;
  final String hint;
  final String confirm;
  final ValueChanged<String?> onDone;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    return TextFieldTapRegion(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 122, end: 280),
        duration: FmpMotion.playerClose,
        curve: FmpMotion.morphCurve,
        builder: (context, width, child) => Container(
          width: width,
          height: touch ? 44 : 40,
          padding: const EdgeInsets.only(left: FmpSpace.s4, right: FmpSpace.s1),
          decoration: BoxDecoration(
            color: colors.fill,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: colors.label2, width: 1.5),
          ),
          child: child,
        ),
        child: Row(
          spacing: FmpSpace.s2,
          children: [
            Expanded(
              child: NameField.bare(
                key: nameKey,
                hint: hint,
                style: TextStyle(
                  fontSize: touch ? 16 : 13,
                  letterSpacing: 0,
                  color: colors.label,
                ),
                onDone: onDone,
              ),
            ),
            ConfirmNameButton(
              label: confirm,
              size: touch ? 36 : 30,
              onTap: () => nameKey.currentState?.submit(),
            ),
          ],
        ),
      ),
    );
  }
}

/// 手機的「建立歌單」：反白的圓鈕。
class _RoundCreate extends StatelessWidget {
  const _RoundCreate({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ShellButton(
    onTap: onTap,
    label: label,
    focusRadius: 999,
    pressScale: FmpMotion.iconPressScale,
    builder: (context, _) => Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: context.fmpColors.accentFill,
        shape: BoxShape.circle,
      ),
      child: FmpIcon(
        FmpIcons.plus,
        size: 20,
        color: context.fmpColors.accentInk,
      ),
    ),
  );
}

/// 清單的一列：封面、名稱、幾首。點了進去；滑鼠移到封面上才有播放鈕。
class _ListRow extends ConsumerStatefulWidget {
  const _ListRow({
    required this.playlist,
    required this.nameField,
    required this.onMenu,
  });

  final LocalPlaylist playlist;
  final Widget? nameField;
  final void Function(Offset at) onMenu;

  static double heightOf({required bool touch}) => touch ? 76 : 66;
  static double coverOf({required bool touch}) => touch ? 56 : 44;

  @override
  ConsumerState<_ListRow> createState() => _ListRowState();
}

class _ListRowState extends ConsumerState<_ListRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    final playlist = widget.playlist;
    final now = ref.watch(sourceStateProvider(playlist.ref));
    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapUp: (details) => widget.onMenu(details.globalPosition),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: ShellButton(
          onTap: () => openLocalPlaylist(context, playlist.ref),
          focusRadius: 10,
          focusInset: true,
          builder: (context, hovered) {
            final aimed =
                !touch &&
                (hovered ||
                    _focused &&
                        FocusManager.instance.highlightMode ==
                            FocusHighlightMode.traditional);
            return AnimatedContainer(
              duration: FmpMotion.fast,
              padding: EdgeInsets.only(
                left: FmpSpace.s2,
                right: touch ? 0 : FmpSpace.s2,
              ),
              decoration: BoxDecoration(
                color: colors.cellHover.withValues(
                  alpha: hovered && !touch ? colors.cellHover.a : 0,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  _cover(context, now, aimed: aimed, touch: touch),
                  const SizedBox(width: FmpSpace.s3),
                  Expanded(
                    child:
                        widget.nameField ??
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              playlist.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: touch ? 15.5 : 13,
                                height: touch ? 20 / 15.5 : 17 / 13,
                                fontWeight: now != null
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                letterSpacing: 0,
                                color: colors.label,
                              ),
                            ),
                            const SizedBox(height: FmpSpace.half),
                            Text(
                              context.t.playlist.count(n: playlist.trackCount),
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: touch ? 13 : 12,
                                height: touch ? 17 / 13 : 16 / 12,
                                letterSpacing: 0,
                                color: colors.label2,
                              ).tabular,
                            ),
                          ],
                        ),
                  ),
                  PreservedFade(
                    opacity: aimed || touch ? 1 : 0,
                    duration: FmpMotion.fast,
                    child: ExcludeFocus(
                      excluding: !aimed && !touch,
                      child: Builder(
                        builder: (context) => PlainIconButton(
                          icon: FmpIcons.more,
                          tooltip: context.t.shell.library.more,
                          size: touch ? 44 : 32,
                          focusable: true,
                          onTap: () =>
                              widget.onMenu(globalRectOf(context).bottomRight),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _cover(
    BuildContext context,
    NowState? now, {
    required bool aimed,
    required bool touch,
  }) {
    const white = Color(0xFFFFFFFF);
    final playlist = widget.playlist;
    final size = _ListRow.coverOf(touch: touch);
    final playable = playlist.trackCount > 0;
    final playing = now == NowState.playing;
    final t = context.t.nowPlaying;
    final veil = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0x8C000000),
        borderRadius: BorderRadius.circular(7),
      ),
      child: switch (now) {
        NowState.loading => const LoadingRing(size: 18, color: white),
        NowState.playing || NowState.paused when !aimed => Theme(
          data: Theme.of(context).copyWith(
            extensions: [
              FmpColors.of(Brightness.dark),
              context.fmpText,
              context.fmpMetrics,
            ],
          ),
          child: Equalizer(playing: playing, label: context.t.queue.nowPlaying),
        ),
        NowState.playing => const FmpIcon(
          FmpIcons.pause,
          size: 18,
          color: white,
        ),
        _ => const FmpIcon(FmpIcons.play, size: 18, color: white),
      },
    );
    return Stack(
      children: [
        CoverHero(
          tag: PlaylistCoverTag(playlist.ref),
          child: SmallPlaylistCover(
            url: playlist.coverUrl,
            size: size,
            radius: 7,
          ),
        ),
        if (playable)
          PreservedFade(
            opacity: aimed || now != null ? 1 : 0,
            duration: FmpMotion.fast,
            child: IgnorePointer(
              ignoring: !aimed,
              child: ExcludeFocus(
                excluding: !aimed,
                child: ShellButton(
                  onTap: () => playOrPauseLocal(ref, playlist.ref),
                  label: playing ? t.pause : t.play,
                  focusRadius: 7,
                  builder: (_, _) => veil,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 三張疊起來的卡片：[tracks] 的封面，最近聽的在中間、再來左邊、右邊；沒給時是
/// 灰色的，中間放音樂庫圖示。
class _StackedCards extends StatelessWidget {
  const _StackedCards({super.key, this.tracks, this.pulled = 0});

  final List<Track>? tracks;

  /// 兩側往中間收了多少，0 到 1：正在打名字時收進來。
  final double pulled;

  static const _size = 128.0;
  static const _radius = 12.0;
  static const _shift = 56.0;
  static const _tilt = 7 * math.pi / 180;

  /// 兩側的封面壓暗到 62%。
  static const _shade = Color(0x61000000);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final front = dark ? const Color(0xFF26282A) : const Color(0xFFE9EBEB);
    final back = dark ? const Color(0xFF18191A) : const Color(0xFFF4F5F5);
    final tracks = this.tracks;

    Widget card(String name, {Color? color, Widget? child}) => DecoratedBox(
      key: Key('empty-library-$name'),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(_radius),
        boxShadow: [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, dark ? .35 : .10),
            offset: const Offset(0, 10),
            blurRadius: 28,
          ),
        ],
      ),
      child: SizedBox.square(dimension: _size, child: child),
    );
    Widget cover(Track track) => ExcludeSemantics(
      child: Cover(
        url: track.largestCoverUrl,
        previewUrl: track.coverUrl,
        size: _size,
        radius: _radius,
        crossFade: true,
      ),
    );
    Widget side(String name, double way, int index) => Transform.translate(
      offset: Offset(way * lerpDouble(_shift, 30, pulled)!, 0),
      child: Transform.scale(
        scale: lerpDouble(.82, .8, pulled),
        child: Transform.rotate(
          angle: way * _tilt * lerpDouble(1, 4 / 7, pulled)!,
          child: tracks == null
              ? card(name, color: back)
              : card(
                  name,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      color: _shade,
                      borderRadius: BorderRadius.circular(_radius),
                    ),
                    child: cover(tracks[index]),
                  ),
                ),
        ),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        side('left', -1, 1),
        side('right', 1, 2),
        if (tracks != null)
          card('front', child: cover(tracks[0]))
        else
          card(
            'front',
            color: front,
            child: Center(
              child: FmpIcon(
                FmpIcons.library,
                size: 44,
                strokeWidth: 1.6,
                color: context.fmpColors.label2,
              ),
            ),
          ),
      ],
    );
  }
}
