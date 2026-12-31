import 'dart:async';
import 'dart:math' as math;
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
import 'package:fmp/ui/common/cover_hero.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/glass_menu.dart' show globalRectOf;
import 'package:fmp/ui/common/inert.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/one_tab_stop.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/playlist/playlist_cover.dart';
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

/// 一排放得下幾張封面、每張多大（根目錄 `DESIGN.md` 第 11 節）。[peek] 是右邊留給
/// 下一張的寬。
///
/// [slack] 是 [width] 裡因為分級放大多出來的（`InterfaceScale.slackOf`），不拿來決定
/// 放幾張。
({int count, double size}) coverGrid(
  double width, {
  double peek = 0,
  double slack = 0,
}) {
  final steady = width - slack;
  final base = steady >= 1400 ? 184 : 144;
  const gap = CoverShelf.gap;
  final count = ((steady + gap) / (base + gap)).floor().clamp(2, 12);
  return (count: count, size: (width - peek - gap * (count - 1)) / count);
}

/// 頁面上一段的標題，字級 17/22 Bold，手機 20/25；[mark] 跟在字後面，[trailing] 靠右。
class SectionTitle extends StatelessWidget {
  const SectionTitle(
    this.text, {
    super.key,
    this.mark,
    this.trailing,
    this.onTap,
  });

  static const height = 28.0;

  /// 標題點得了時，觸控那一列高 44。
  static const touchHeight = 44.0;

  final String text;
  final Widget? mark;
  final Widget? trailing;

  /// 點標題打開整段；給了字後面有一個箭頭。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: onTap != null && FormFactor.of(context).density == Density.touch
        ? touchHeight
        : height,
    child: Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(child: _title(context)),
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

  Widget _title(BuildContext context) {
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    final title = Semantics(
      header: true,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: phone ? 20 : 17,
          height: phone ? 25 / 20 : 22 / 17,
          fontWeight: FontWeight.w700,
          letterSpacing: 0,
          color: context.fmpColors.label,
        ),
      ),
    );
    if (onTap == null) return title;
    final line = MediaQuery.textScalerOf(context).scale(phone ? 25 : 22);
    return ShellButton(
      onTap: onTap,
      focusRadius: 6,
      // 觸控的點擊區補到 44。
      hitPadding: EdgeInsets.symmetric(
        vertical: FormFactor.of(context).density == Density.touch
            ? math.max(0, (touchHeight - line) / 2)
            : 0,
      ),
      builder: (context, hovered) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: FmpSpace.s1,
        children: [
          Flexible(child: title),
          FmpIcon(
            FmpIcons.chevR,
            size: 16,
            color: hovered ? context.fmpColors.label : context.fmpColors.label2,
          ),
        ],
      ),
    );
  }
}

/// 一排封面（根目錄 `DESIGN.md` 第 11 節），怎麼翻見 [Shelf]。
class CoverShelf extends StatelessWidget {
  const CoverShelf({
    super.key,
    required this.title,
    required this.insets,
    required this.count,
    required this.itemBuilder,
    this.onTitle,
  });

  /// 點標題看全部。
  final VoidCallback? onTitle;

  /// 右邊留給下一張：看得到 28，加上封面之間的 [gap]。
  static const peek = 28 + gap;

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
    // 放得下全部時不留下一張的位置，右邊才對得齊。
    grid: (width, slack) => coverGrid(
      width,
      peek: count > coverGrid(width, slack: slack).count ? peek : 0,
      slack: slack,
    ),
    onTitle: onTitle,
    itemBuilder: itemBuilder,
  );
}

/// 橫的一排（封面、榜卡）。放不下時標題右邊有左右箭頭，一次翻一排，到底的那顆
/// 變淡；也能直接拖、用觸控板橫掃。往左捲時內容從側欄底下過（[insets] 是內容離
/// 頁面兩側多遠）。觸控沒有箭頭，靠右邊露出的一截看得出後面還有。
///
/// 鍵盤：一整排是一個 Tab 停點，← → 換一張（[OneTabStop]）。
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
    this.onTitle,
  });

  final String title;

  /// 點標題看全部。
  final VoidCallback? onTitle;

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
                onTap: widget.onTitle,
                trailing: arrows || widget.note != null
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: FmpSpace.s2,
                        children: [
                          if (widget.note case final note?)
                            // 標題至少留三分之一。
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth:
                                    (box.maxWidth - insets.horizontal) * 2 / 3,
                              ),
                              child: note,
                            ),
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
                child: ClipRect(
                  // 捲動區自己會貼著框裁掉焦點外框。
                  clipper: const AroundRings(),
                  child: SingleChildScrollView(
                    controller: _scroll,
                    clipBehavior: Clip.none,
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.only(
                      left: insets.left,
                      right: mouse ? 0 : insets.right,
                    ),
                    child: OneTabStop(
                      count: widget.count,
                      builder: (context, item) => Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: widget.gap,
                        children: [
                          for (var i = 0; i < widget.count; i++)
                            item(i, widget.itemBuilder(context, i, size)),
                        ],
                      ),
                    ),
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

/// 封面架與格子裡的一張（決定 0141、0172）：封面、名稱、一行小字。播放鈕平常沒有，
/// 滑鼠移上去或鍵盤停在卡上才出現，觸控沒有；正在播的用等化器標示。
class CoverCard extends ConsumerStatefulWidget {
  /// 歌：點哪裡都是播，是目前這首就暫停或繼續。
  CoverCard.track(Track this.track, {super.key, required this.size})
    : coverUrl = track.largestCoverUrl,
      title = track.title,
      detail = track.author,
      pluginId = null,
      source = null,
      heroTag = null,
      onOpen = null,
      onMenu = null,
      nameField = null,
      onPlay = null;

  /// 歌單：點了進去（[onOpen]），只有封面上的播放鈕直接播（[onPlay]）。[source] 是
  /// 它在佇列裡的身分（`QueueSource.id`），[heroTag] 讓封面移到打開的那一頁。
  const CoverCard.playlist({
    super.key,
    required this.size,
    required this.coverUrl,
    required this.title,
    required this.detail,
    required VoidCallback this.onOpen,
    required this.onPlay,
    this.onMenu,
    this.nameField,
    this.pluginId,
    this.source,
    this.heroTag,
  }) : track = null;

  final double size;
  final Track? track;
  final String? coverUrl;
  final String title;

  /// 沒有就不留那一行。
  final String? detail;

  /// 小字前面的音源符號。
  final String? pluginId;
  final Object? source;
  final Object? heroTag;
  final VoidCallback? onOpen;

  /// 沒有歌的歌單是 null：沒有播放鈕。
  final VoidCallback? onPlay;

  /// 右鍵，與名稱旁邊的 ⋯（全域座標）。
  final void Function(Offset at)? onMenu;

  /// 正在就地打名字：代替名稱。
  final Widget? nameField;

  static const radius = 12.0;

  /// 名稱最多兩行、小字一行時的高。
  static double heightOf(
    double size, {
    required TextScaler textScaler,
    required bool touch,
  }) =>
      size +
      FmpSpace.s2 +
      textScaler.scale(touch ? 2 * 20 + 17 : 2 * 18 + 16) +
      FmpSpace.half;

  @override
  ConsumerState<CoverCard> createState() => _CoverCardState();
}

class _CoverCardState extends ConsumerState<CoverCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final card = widget;
    final track = card.track;
    final touch = FormFactor.of(context).density == Density.touch;
    final now = track != null
        ? ref.watch(nowStateFor(track.ref))
        : card.source == null
        ? null
        : ref.watch(sourceStateProvider(card.source!));
    Widget cover = track == null && card.coverUrl == null
        ? SmallPlaylistCover(
            url: null,
            size: card.size,
            radius: CoverCard.radius,
            glyph: 36,
          )
        : Cover(url: card.coverUrl, size: card.size, radius: CoverCard.radius);
    if (card.heroTag case final tag?) cover = CoverHero(tag: tag, child: cover);
    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapUp: track == null
          ? card.onMenu == null
                ? null
                : (details) => card.onMenu!(details.globalPosition)
          : (details) => unawaited(
              showTrackActions(context, ref, [
                track,
              ], at: details.globalPosition),
            ),
      // 焦點在卡片或它的播放鈕上。
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: ShellButton(
          onTap: track == null
              ? card.onOpen
              : () => unawaited(tapTrack(context, ref, track)),
          focusRadius: CoverCard.radius,
          builder: (context, hovered) {
            final aimed =
                !touch &&
                (hovered ||
                    _focused &&
                        FocusManager.instance.highlightMode ==
                            FocusHighlightMode.traditional);
            return SizedBox(
              width: card.size,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      RepaintBoundary(child: cover),
                      Positioned(
                        right: FmpSpace.s2,
                        bottom: FmpSpace.s2,
                        child: _disc(now, aimed: aimed, touch: touch),
                      ),
                    ],
                  ),
                  const SizedBox(height: FmpSpace.s2),
                  if (card.nameField case final field?)
                    field
                  else
                    _named(
                      aimed: aimed,
                      touch: touch,
                      child: Text(
                        card.title,
                        maxLines: track == null ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: touch ? 15 : 13,
                          height: touch ? 20 / 15 : 18 / 13,
                          fontWeight: now != null
                              ? FontWeight.w700
                              : FontWeight.w500,
                          letterSpacing: 0,
                          color: colors.label,
                        ),
                      ),
                    ),
                  const SizedBox(height: FmpSpace.half),
                  if (card.detail case final detail?)
                    Row(
                      spacing: FmpSpace.s1,
                      children: [
                        if (card.pluginId case final id?)
                          SourceMarkIcon(pluginId: id, size: 13),
                        Flexible(
                          child: Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: touch ? 13 : 12,
                              height: touch ? 17 / 13 : 16 / 12,
                              letterSpacing: 0,
                              color: colors.label2,
                            ).tabular,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// 名稱，有選單時右邊是 ⋯：滑鼠移上去才看得到，觸控一直在。
  Widget _named({
    required bool aimed,
    required bool touch,
    required Widget child,
  }) {
    final menu = widget.onMenu;
    if (menu == null) return child;
    final size = touch ? 44.0 : 28.0;
    final line = MediaQuery.textScalerOf(context).scale(touch ? 20 : 18);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: EdgeInsets.only(right: touch ? FmpSpace.s8 : FmpSpace.s6),
          child: SizedBox(width: double.infinity, child: child),
        ),
        Positioned(
          top: (line - size) / 2,
          right: touch ? -12 : -6,
          child: PreservedFade(
            opacity: aimed || touch ? 1 : 0,
            duration: FmpMotion.fast,
            child: ExcludeFocus(
              excluding: !aimed && !touch,
              child: Builder(
                builder: (context) => PlainIconButton(
                  icon: FmpIcons.more,
                  tooltip: context.t.shell.library.more,
                  size: size,
                  focusable: true,
                  onTap: () => menu(globalRectOf(context).bottomRight),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 封面右下角：平常沒有，移上去是播放或暫停，正在播是等化器。
  Widget _disc(NowState? now, {required bool aimed, required bool touch}) {
    if (widget.track == null && widget.onPlay == null) {
      return const SizedBox.shrink();
    }
    final shown = aimed || now != null;
    return PreservedFade(
      opacity: shown ? 1 : 0,
      duration: FmpMotion.fast,
      child: IgnorePointer(
        ignoring: !aimed,
        child: _PlayDisc(
          now: now,
          aimed: aimed,
          onTap: widget.onPlay,
          size: touch ? 36 : 40,
        ),
      ),
    );
  }
}

/// 封面右下角的圓：移上去是白底的播放、暫停；沒移上去時是暗底的等化器或載入圈。
/// [onTap] 是歌單的直接播，鍵盤選得到；歌的是 null，點擊算在整張卡片上。
class _PlayDisc extends StatelessWidget {
  const _PlayDisc({
    required this.now,
    required this.aimed,
    required this.size,
    this.onTap,
  });

  final NowState? now;
  final bool aimed;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ink = aimed ? const Color(0xFF141616) : const Color(0xFFFFFFFF);
    final pausing = now == NowState.playing;
    final Widget glyph = switch (now) {
      NowState.loading => LoadingRing(size: 18, color: ink),
      NowState.playing || NowState.paused when !aimed => Theme(
        data: Theme.of(context).copyWith(
          extensions: [
            FmpColors.of(Brightness.dark),
            context.fmpText,
            context.fmpMetrics,
          ],
        ),
        child: Equalizer(playing: pausing, label: context.t.queue.nowPlaying),
      ),
      NowState.playing => FmpIcon(FmpIcons.pause, size: 18, color: ink),
      _ => FmpIcon(FmpIcons.play, size: 18, color: ink),
    };
    final disc = AnimatedContainer(
      duration: FmpMotion.fast,
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: aimed ? const Color(0xFFF4F5F5) : const Color(0x8C000000),
        shape: BoxShape.circle,
      ),
      child: glyph,
    );
    if (onTap == null) return disc;
    final t = context.t.nowPlaying;
    final label = pausing ? t.pause : t.play;
    // 平常看不到，鍵盤走到卡片上才出現，再按一次 Tab 到它。
    return ExcludeFocus(
      excluding: !aimed,
      child: ShellButton(
        onTap: onTap,
        tooltip: label,
        label: label,
        focusRadius: 999,
        pressScale: FmpMotion.iconPressScale,
        builder: (_, _) => disc,
      ),
    );
  }
}
