import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/inert.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 有封面正從側欄底下過：只有這時側欄才需要真的玻璃（決定 0144）。
final sideSeeThroughProvider = NotifierProvider<SideSeeThrough, bool>(
  SideSeeThrough.new,
);

class SideSeeThrough extends Notifier<bool> {
  final _under = <Object>{};

  @override
  bool build() => false;

  /// [shelf] 的封面現在有沒有在側欄底下。
  void mark(Object shelf, {required bool under}) {
    under ? _under.add(shelf) : _under.remove(shelf);
    if (ref.mounted) state = _under.isNotEmpty;
  }
}

/// 一排放得下幾張封面、每張多大（根目錄 `DESIGN.md` 第 11 節）：整張整張放，
/// 右邊不切掉半張。
///
/// [slack] 是 [width] 裡因為分級放大多出來的（`InterfaceScale.slackOf`），不拿來決定
/// 放幾張。
({int count, double size}) coverGrid(double width, {double slack = 0}) {
  final steady = width - slack;
  final base = steady >= 1400 ? 184 : 144;
  const gap = CoverShelf.gap;
  final count = ((steady + gap) / (base + gap)).floor().clamp(2, 12);
  return (count: count, size: (width - gap * (count - 1)) / count);
}

/// 頁面上一段的標題，字級 17/22 Bold；[mark] 跟在字後面，[trailing] 靠右。
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.mark, this.trailing});

  static const height = 28.0;

  final String text;
  final Widget? mark;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Semantics(
                  header: true,
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      height: 22 / 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0,
                      color: context.fmpColors.label,
                    ),
                  ),
                ),
              ),
              if (mark case final mark?) ...[
                const SizedBox(width: FmpSpace.s2),
                mark,
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// 一排封面（根目錄 `DESIGN.md` 第 11 節），怎麼翻見 [Shelf]。
class CoverShelf extends StatelessWidget {
  const CoverShelf({
    super.key,
    required this.title,
    required this.insets,
    required this.count,
    required this.itemBuilder,
  });

  /// 封面之間。
  static const gap = FmpSpace.s4;
  static const _touchCover = 152.0;

  final String title;
  final EdgeInsets insets;
  final int count;

  /// 第 index 張，邊長 size。
  final Widget Function(BuildContext context, int index, double size)
  itemBuilder;

  @override
  Widget build(BuildContext context) => Shelf(
    title: title,
    insets: insets,
    count: count,
    gap: gap,
    touchSize: _touchCover,
    grid: (width, slack) => coverGrid(width, slack: slack),
    itemBuilder: itemBuilder,
  );
}

/// 橫的一排（封面、榜卡）。放不下時標題右邊有左右箭頭，一次翻一排，到底的那顆
/// 變淡；也能直接拖、用觸控板橫掃。往左捲時內容從側欄底下過（[insets] 是內容離
/// 頁面兩側多遠）。觸控沒有箭頭，靠右邊露出的一截看得出後面還有。
class Shelf extends ConsumerStatefulWidget {
  const Shelf({
    super.key,
    required this.title,
    required this.insets,
    required this.count,
    required this.gap,
    required this.touchSize,
    required this.grid,
    required this.itemBuilder,
    this.note,
  });

  final String title;

  /// 標題右邊、箭頭前面的一小塊。
  final Widget? note;
  final EdgeInsets insets;
  final int count;

  /// 兩張之間。
  final double gap;

  /// 觸控時每張的寬。
  final double touchSize;

  /// 滑鼠時一排放幾張、每張多寬。slack 是 width 裡因為分級放大多出來的
  /// （`InterfaceScale.slackOf`），不拿來決定放幾張。
  final ({int count, double size}) Function(double width, double slack) grid;

  /// 第 index 張，寬 size。
  final Widget Function(BuildContext context, int index, double size)
  itemBuilder;

  @override
  ConsumerState<Shelf> createState() => _ShelfState();
}

class _ShelfState extends ConsumerState<Shelf> {
  final _scroll = ScrollController();
  late final SideSeeThrough _side;

  /// 直向捲動的頁面；不在捲動區裡是 null。
  ScrollPosition? _page;

  /// 有封面在側欄底下：往左捲過，而且這一排還在畫面上（決定 0157）。
  bool _under = false;

  /// 往前、往後還有沒有。
  bool _back = false;
  bool _forward = false;

  @override
  void initState() {
    super.initState();
    _side = ref.read(sideSeeThroughProvider.notifier);
    _scroll.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final page = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (page == _page) return;
    _page?.removeListener(_syncUnder);
    _page = page?..addListener(_syncUnder);
  }

  @override
  void dispose() {
    _page?.removeListener(_syncUnder);
    // 不能在卸載的途中改 provider。
    scheduleMicrotask(() => _side.mark(this, under: false));
    _scroll.dispose();
    super.dispose();
  }

  void _sync() {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final back = position.pixels > 1;
    final forward = position.pixels < position.maxScrollExtent - 1;
    if (back != _back || forward != _forward) {
      setState(() {
        _back = back;
        _forward = forward;
      });
    }
    _syncUnder();
  }

  void _syncUnder() {
    if (!mounted) return;
    final under = _back && _onPage();
    if (under == _under) return;
    _under = under;
    _side.mark(this, under: under);
  }

  /// 這一排有沒有還在頁面的可見範圍裡。
  bool _onPage() {
    final page = _page;
    final shelf = context.findRenderObject();
    final viewport = RenderAbstractViewport.maybeOf(shelf);
    if (page == null || shelf is! RenderBox || viewport == null) return true;
    final top = viewport.getOffsetToReveal(shelf, 0).offset;
    return top + shelf.size.height > page.pixels &&
        top < page.pixels + page.viewportDimension;
  }

  void _turn(double by) {
    final position = _scroll.position;
    final to = (position.pixels + by).clamp(0.0, position.maxScrollExtent);
    if (FmpMotion.reduced(context)) {
      _scroll.jumpTo(to);
    } else {
      unawaited(
        _scroll.animateTo(
          to,
          duration: FmpMotion.morph,
          curve: FmpMotion.morphCurve,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final insets = widget.insets;
    final mouse = FormFactor.of(context).density == Density.pointer;
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    return LayoutBuilder(
      builder: (context, box) {
        final grid = widget.grid(
          box.maxWidth - insets.horizontal,
          InterfaceScale.slackOf(context),
        );
        final size = mouse ? grid.size : widget.touchSize;
        final page = grid.count * (size + widget.gap);
        final arrows = mouse && widget.count > grid.count;
        final t = context.t.shelf;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.only(left: insets.left, right: insets.right),
              child: SectionTitle(
                widget.title,
                trailing: arrows || widget.note != null
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: FmpSpace.s2,
                        children: [
                          ?widget.note,
                          if (arrows) ...[
                            _Arrow(
                              forward: false,
                              label: t.back,
                              enabled: _back,
                              onTap: () => _turn(-page),
                            ),
                            _Arrow(
                              forward: true,
                              label: t.forward,
                              enabled: _forward,
                              onTap: () => _turn(page),
                            ),
                          ],
                        ],
                      )
                    : null,
              ),
            ),
            if (widget.count > 0) const SizedBox(height: FmpSpace.s3),
            Padding(
              padding: EdgeInsets.only(right: mouse ? insets.right : 0),
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  scrollbars: false,
                  dragDevices: PointerDeviceKind.values.toSet(),
                ),
                child: SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.only(
                    left: insets.left,
                    right: mouse ? 0 : insets.right,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: widget.gap,
                    children: [
                      for (var i = 0; i < widget.count; i++)
                        widget.itemBuilder(context, i, size),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow({
    required this.forward,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final bool forward;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => PreservedFade(
    opacity: enabled ? 1 : .3,
    duration: FmpMotion.fast,
    child: Inert(
      inert: !enabled,
      child: RotatedBox(
        quarterTurns: forward ? 0 : 2,
        child: PlainIconButton(
          icon: FmpIcons.chevR,
          tooltip: label,
          size: 28,
          focusable: true,
          onTap: onTap,
        ),
      ),
    ),
  );
}

/// 封面架與格子裡的一張（決定 0141）：封面、名稱、一行小字。
class CoverCard extends ConsumerWidget {
  /// 歌：點哪裡都是播，是目前這首就暫停或繼續。
  CoverCard.track(Track this.track, {super.key, required this.size})
    : coverUrl = track.largestCoverUrl,
      title = track.title,
      detail = track.author,
      onOpen = null,
      onPlay = null;

  /// 歌單：點了進去（[onOpen]），只有封面上的播放鈕直接播（[onPlay]）。
  const CoverCard.playlist({
    super.key,
    required this.size,
    required this.coverUrl,
    required this.title,
    required this.detail,
    required VoidCallback this.onOpen,
    required VoidCallback this.onPlay,
  }) : track = null;

  final double size;
  final Track? track;
  final String? coverUrl;
  final String title;
  final String detail;
  final VoidCallback? onOpen;
  final VoidCallback? onPlay;

  static const _radius = 12.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.fmpColors;
    final track = this.track;
    final now = track == null ? null : ref.watch(nowStateFor(track.ref));
    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapUp: track == null
          ? null
          : (details) => unawaited(
              showTrackActions(context, ref, [
                track,
              ], at: details.globalPosition),
            ),
      child: ShellButton(
        onTap: track == null
            ? onOpen
            : () => unawaited(tapTrack(context, ref, track)),
        focusRadius: _radius,
        builder: (context, hovered) => SizedBox(
          width: size,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  RepaintBoundary(
                    child: Cover(url: coverUrl, size: size, radius: _radius),
                  ),
                  Positioned(
                    right: FmpSpace.s2,
                    bottom: FmpSpace.s2,
                    child: PreservedFade(
                      opacity: hovered || now != null ? 1 : 0,
                      duration: FmpMotion.fast,
                      child: _PlayDisc(
                        now: now,
                        hovered: hovered,
                        onTap: onPlay,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: FmpSpace.s2),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 17 / 13,
                  fontWeight: now != null ? FontWeight.w700 : FontWeight.w600,
                  letterSpacing: 0,
                  color: colors.label,
                ),
              ),
              const SizedBox(height: FmpSpace.half),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 16 / 12,
                  letterSpacing: 0,
                  color: colors.label2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 封面右下角的白圓：播放、暫停、等化器或載入圈。[onTap] 是歌單的直接播；歌的
/// 是 null，點擊算在整張卡片上。
class _PlayDisc extends StatelessWidget {
  const _PlayDisc({required this.now, required this.hovered, this.onTap});

  final NowState? now;
  final bool hovered;
  final VoidCallback? onTap;

  static const _ink = Color(0xFF141616);

  @override
  Widget build(BuildContext context) {
    final Widget glyph = switch (now) {
      NowState.loading => const LoadingRing(size: 18, color: _ink),
      NowState.playing when !hovered => Theme(
        data: Theme.of(context).copyWith(
          extensions: [
            FmpColors.of(Brightness.light),
            context.fmpText,
            context.fmpMetrics,
          ],
        ),
        child: Equalizer(playing: true, label: context.t.queue.nowPlaying),
      ),
      NowState.playing => const FmpIcon(FmpIcons.pause, size: 18, color: _ink),
      _ => const FmpIcon(FmpIcons.play, size: 18, color: _ink),
    };
    final disc = Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: Color(0xFFF4F5F5),
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: glyph,
    );
    if (onTap == null) return disc;
    final label = context.t.nowPlaying.play;
    return ShellButton(
      onTap: onTap,
      tooltip: label,
      label: label,
      pressScale: FmpMotion.iconPressScale,
      builder: (_, _) => disc,
    );
  }
}
