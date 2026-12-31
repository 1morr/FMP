import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/search/search.dart';
import 'package:fmp/ui/common/fmp_button.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/source_error_card.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/playlist/edit_playlist.dart';
import 'package:fmp/ui/search/search_parts.dart' show searchErrorReason;
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 沒打字時給人挑的歌：最近聽的；沒聽過歌時是今日熱門。
({String title, List<Track> tracks}) suggestedSongs(
  BuildContext context,
  WidgetRef ref,
) {
  final recent = ref.watch(playHistoryProvider);
  return recent.isNotEmpty
      ? (title: context.t.playlist.addSongs.recent, tracks: recent)
      : (
          title: context.t.home.today,
          tracks: ref.watch(chartsProvider.select((c) => c.todayHot)),
        );
}

/// 加歌的一列：點列是試聽，右邊的「＋」加進 [playlist]，加了變成反白的勾，再按一次
/// 拿掉。
class AddSongRow extends ConsumerStatefulWidget {
  const AddSongRow({super.key, required this.playlist, required this.track});

  final LocalPlaylistRef playlist;
  final Track track;

  @override
  ConsumerState<AddSongRow> createState() => _AddSongRowState();
}

class _AddSongRowState extends ConsumerState<AddSongRow> {
  /// 多 P 影片加進去的是它的每一個分 P，拿掉時一起拿掉。
  List<Track>? _added;
  bool _busy = false;

  Future<void> _toggle({required bool inside}) async {
    if (_busy) return;
    _busy = true;
    final edits = PlaylistEdits.of(context);
    final track = widget.track;
    if (inside) {
      await edits.put(widget.playlist, _added ?? [track], inside: false);
    } else {
      final expand = partsExpander(
        context,
        ProviderScope.containerOf(context, listen: false),
      );
      final all = await expand([track]);
      if (all != null) {
        // 先記下來：加進去之後靠它認得這一列已經在裡面。
        if (mounted) setState(() => _added = all);
        await edits.put(widget.playlist, all, inside: true);
      }
    }
    _busy = false;
  }

  @override
  Widget build(BuildContext context) {
    final touch = FormFactor.of(context).density == Density.touch;
    final colors = context.fmpColors;
    final t = context.t.playlist.addSongs;
    final track = widget.track;
    final wanted = _added?.firstOrNull?.ref ?? track.ref;
    final inside = ref.watch(
      playlistTracksProvider(widget.playlist)
          .select((tracks) => tracks?.any((t) => t.ref == wanted) ?? false),
    );
    final size = touch ? 44.0 : 32.0;
    return TrackRow(
      track: track,
      height: touch ? TrackRow.touchHeight : TrackRow.height66,
      showDuration: false,
      authorColumnFrom: double.infinity,
      onMenu: (_) {},
      trailing: Padding(
        // 觸控的列右邊沒有內距，圓鈕自己讓開。
        padding: EdgeInsets.only(right: touch ? FmpSpace.s2 : 0),
        child: ShellButton(
          onTap: () => unawaited(_toggle(inside: inside)),
          label: inside
              ? t.takeOut(title: track.title)
              : t.add(title: track.title),
          selected: inside,
          focusRadius: 999,
          pressScale: FmpMotion.iconPressScale,
          builder: (context, hovered) => AnimatedContainer(
            duration: FmpMotion.fast,
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: inside
                  ? colors.accentFill
                  : hovered
                  ? colors.fill2
                  : colors.fill,
              shape: BoxShape.circle,
            ),
            child: PreservedSwitcher(
              alignment: Alignment.center,
              duration: FmpMotion.fast,
              child: FmpIcon(
                inside ? FmpIcons.check : FmpIcons.plus,
                key: ValueKey(inside),
                size: 18,
                color: inside ? colors.accentInk : colors.label,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 打開「加歌」：電腦是置中的框，手機幾乎蓋滿整頁。
Future<void> showAddSongs(BuildContext context, LocalPlaylistRef playlist) {
  if (FormFactor.of(context).widthClass == WidthClass.narrow) {
    return showBottomSheetRoute<void>(
      context,
      builder: (context) {
        final media = MediaQuery.of(context);
        return Padding(
          padding: EdgeInsets.only(
            left: FmpSpace.s2,
            right: FmpSpace.s2,
            top: media.viewPadding.top + FmpSpace.s4,
            bottom: FmpSpace.s2 + media.viewInsets.bottom,
          ),
          child: _AddSongs(playlist: playlist, radius: 36),
        );
      },
    );
  }
  final reduced = FmpMotion.reduced(context);
  return Navigator.of(context, rootNavigator: true).push(
    PreservedDialogRoute<void>(
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: context.fmpColors.scrim,
      transitionDuration: FmpMotion.panelOpen,
      closeDuration: FmpMotion.menuClose,
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: FmpMotion.outCurve,
        );
        final faded = GlassFade(opacity: curved, child: child);
        return reduced
            ? faded
            : ScaleTransition(
                key: const Key('add-songs-scale'),
                scale: Tween(begin: .96, end: 1.0).animate(curved),
                child: faded,
              );
      },
      pageBuilder: (context, _, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(FmpSpace.s6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540, maxHeight: 660),
            child: _AddSongs(playlist: playlist, radius: 24),
          ),
        ),
      ),
    ),
  );
}

class _AddSongs extends ConsumerStatefulWidget {
  const _AddSongs({required this.playlist, required this.radius});

  final LocalPlaylistRef playlist;
  final double radius;

  @override
  ConsumerState<_AddSongs> createState() => _AddSongsState();
}

class _AddSongsState extends ConsumerState<_AddSongs> {
  final _text = TextEditingController();
  final _focus = FocusNode(debugLabel: 'add songs');
  final _scroll = ScrollController();

  /// 停下來這麼久才搜，一邊打不會一直問音源。
  static const _pause = Duration(milliseconds: 500);
  Timer? _waiting;

  /// 沒有網路時從這裡找：聽過的和歌單裡的。
  List<Track>? _known;

  String get _query => _text.text.trim();

  @override
  void initState() {
    super.initState();
    _text.addListener(_onText);
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _waiting?.cancel();
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _last = '';

  void _onText() {
    if (_query == _last) return;
    _last = _query;
    setState(() {});
    _waiting?.cancel();
    if (_query.isNotEmpty) _waiting = Timer(_pause, _search);
  }

  void _search() {
    _waiting?.cancel();
    if (_query.isEmpty) return;
    unawaited(ref.read(addSongsSearchProvider.notifier).search(_query));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _onScroll() {
    if (_query.isEmpty) return;
    if (_scroll.position.extentAfter < _scroll.position.viewportDimension) {
      ref.read(addSongsSearchProvider.notifier).loadMore();
    }
  }

  Future<void> _readKnown() async {
    if (_known != null) return;
    _known = const [];
    final heard = ref.read(playHistoryProvider);
    var saved = const <Track>[];
    try {
      saved = await ref.read(playlistsProvider.notifier).everySong();
    } on Object {
      // 讀不到就只找聽過的。
    }
    final seen = <TrackRef>{};
    if (!mounted) return;
    setState(() {
      _known = [
        for (final track in heard.followedBy(saved))
          if (seen.add(track.ref)) track,
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    final name = ref.watch(
      playlistsProvider.select(
        (all) =>
            all?.where((p) => p.ref == widget.playlist).firstOrNull?.name ?? '',
      ),
    );
    final style = TextStyle(
      fontSize: touch ? 16 : 13,
      letterSpacing: 0,
      color: colors.label,
    );
    final height = touch ? 44.0 : 36.0;
    return Glass(
      variant: GlassVariant.thick,
      radius: widget.radius,
      child: Material(
        type: MaterialType.transparency,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: t.playlist.add,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              FmpSpace.s4,
              FmpSpace.s5,
              FmpSpace.s4,
              0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s2),
                  child: Row(
                    spacing: FmpSpace.s3,
                    children: [
                      Expanded(
                        child: Text(
                          t.playlist.addSongs.title(name: name),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            height: 22 / 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0,
                            color: colors.label,
                          ),
                        ),
                      ),
                      FmpButton(
                        label: t.playlist.done,
                        variant: FmpButtonVariant.primary,
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: FmpSpace.s4),
                Container(
                  height: height,
                  margin: const EdgeInsets.symmetric(horizontal: FmpSpace.s2),
                  padding: const EdgeInsets.only(left: FmpSpace.s4),
                  decoration: BoxDecoration(
                    color: colors.fill,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    children: [
                      FmpIcon(FmpIcons.search, size: 16, color: colors.label2),
                      const SizedBox(width: FmpSpace.s2),
                      Expanded(
                        child: CallbackShortcuts(
                          bindings: {
                            if (_text.text.isNotEmpty)
                              const SingleActivator(LogicalKeyboardKey.escape):
                                  _text.clear,
                          },
                          child: TextField(
                            controller: _text,
                            focusNode: _focus,
                            autofocus: !touch,
                            style: style,
                            cursorColor: colors.accent,
                            textInputAction: TextInputAction.search,
                            onEditingComplete: _search,
                            textAlignVertical: TextAlignVertical.center,
                            decoration: InputDecoration(
                              isCollapsed: true,
                              border: InputBorder.none,
                              prefixIcon: SizedBox(height: height),
                              prefixIconConstraints: const BoxConstraints(),
                              hintText: t.playlist.addSongs.search,
                              hintStyle: style.copyWith(color: colors.label2),
                            ),
                          ),
                        ),
                      ),
                      if (_text.text.isNotEmpty)
                        PlainIconButton(
                          icon: FmpIcons.close,
                          tooltip: t.playlist.clearFind,
                          size: height,
                          focusable: true,
                          onTap: () {
                            _text.clear();
                            _focus.requestFocus();
                          },
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: FmpSpace.s4),
                Expanded(child: _results(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _results(BuildContext context) {
    final t = context.t;
    final colors = context.fmpColors;
    if (_query.isEmpty) {
      final (:title, :tracks) = suggestedSongs(context, ref);
      return _list(context, tracks, heading: title);
    }
    final search = ref.watch(addSongsSearchProvider);
    final waiting =
        search == null ||
        search.query != _query ||
        search.starting ||
        search.tracks.isEmpty && search.sources.any((s) => s.loading);
    if (waiting) {
      return Align(
        alignment: const Alignment(0, -.6),
        child: LoadingRing(size: 20, color: colors.label2),
      );
    }
    if (search.tracks.isEmpty &&
        search.sources.isNotEmpty &&
        search.sources.every((s) => s.error is NetworkError)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_readKnown());
      });
      final words = _query.toLowerCase();
      return _list(context, [
        for (final track in _known ?? const <Track>[])
          if ('${track.title} ${track.author}'.toLowerCase().contains(words))
            track,
      ], heading: t.playlist.addSongs.offline);
    }
    if (search.tracks.isEmpty) {
      final failed = search.sources.where((s) => s.error != null).toList();
      return _Nothing(
        title: failed.isEmpty
            ? t.search.empty.title(query: _query)
            : t.search.error.title(
                source: failed.map((s) => s.manifest.name).join('、'),
              ),
        action: failed.isEmpty
            ? t.search.empty.startOver
            : t.search.error.retry,
        onTap: failed.isEmpty
            ? () {
                _text.clear();
                _focus.requestFocus();
              }
            : _search,
      );
    }
    return _list(context, search.tracks);
  }

  Widget _list(BuildContext context, List<Track> tracks, {String? heading}) {
    final touch = FormFactor.of(context).density == Density.touch;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
        stops: [0, bounds.height < 48 ? 1 : 1 - 24 / bounds.height, 1],
      ).createShader(bounds),
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          if (heading != null)
            SliverPadding(
              padding: const EdgeInsets.only(
                left: FmpSpace.s2,
                bottom: FmpSpace.s1,
              ),
              sliver: SliverToBoxAdapter(
                child: Text(
                  heading,
                  style: TextStyle(
                    fontSize: 15,
                    height: 20 / 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0,
                    color: context.fmpColors.label,
                  ),
                ),
              ),
            ),
          SliverFixedExtentList.builder(
            itemExtent: touch ? TrackRow.touchHeight : TrackRow.height66,
            itemCount: tracks.length,
            itemBuilder: (context, i) => AddSongRow(
              key: ValueKey((tracks[i].ref, i)),
              playlist: widget.playlist,
              track: tracks[i],
            ),
          ),
          // 有的音源沒回來：找到的照列，下面說哪一個、可以只重試它。
          if (heading == null)
            for (final source
                in ref.watch(addSongsSearchProvider)?.sources ??
                    const <SourceResults>[])
              if (source.error != null)
                SliverToBoxAdapter(
                  child: SourceErrorCard(
                    pluginId: source.manifest.id,
                    title: context.t.search.error.title(
                      source: source.manifest.name,
                    ),
                    reason: searchErrorReason(
                      context.t,
                      source.error!,
                      source.manifest.name,
                    ),
                    retryLabel: context.t.search.error.retry,
                    margin: const EdgeInsets.all(FmpSpace.s2),
                    onRetry: () => ref
                        .read(addSongsSearchProvider.notifier)
                        .retry(source.manifest.id),
                  ),
                ),
          const SliverToBoxAdapter(child: SizedBox(height: FmpSpace.s4)),
        ],
      ),
    );
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing({
    required this.title,
    required this.action,
    required this.onTap,
  });

  final String title;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: FmpSpace.s14),
      Text(
        title,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 17,
          height: 22 / 17,
          fontWeight: FontWeight.w700,
          letterSpacing: 0,
          color: context.fmpColors.label,
        ),
      ),
      const SizedBox(height: FmpSpace.s4),
      FmpButton(label: action, onTap: onTap, touchTarget: true),
    ],
  );
}
