import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/traffic_lights.dart';
import 'package:fmp/platform/window_chrome.dart';
import 'package:fmp/platform/window_drag.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/player/ambient_colors.dart';
import 'package:fmp/ui/player/player_background.dart';
import 'package:fmp/ui/player/player_controls.dart';
import 'package:fmp/ui/player/player_queue.dart';
import 'package:fmp/ui/player/player_swipe.dart';
import 'package:fmp/ui/shell/caption_buttons.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/toast/toast_layer.dart';
import 'package:fmp/ui/track_info/track_info.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// 桌面與橫向兩欄的右欄要不要顯示佇列（頂列右端的「佇列」開關）：預設開，
/// 這次開 App 期間記住。
final playerQueueShownProvider = NotifierProvider<PlayerQueueShown, bool>(
  PlayerQueueShown.new,
);

class PlayerQueueShown extends Notifier<bool> {
  @override
  bool build() => true;

  void toggle() => state = !state;
}

/// 全螢幕播放頁（根目錄 `DESIGN.md`）：蓋住整個外殼，背景的顏色從封面取，深色
/// 主題白字、淺色主題深字。手機與平板直向是「佇列 ← 封面」左右滑
/// （[PlayerSwipe]）；桌面、窄視窗與平板橫向是兩欄：左邊封面與控制，右邊佇列
/// （頂列右端可關）。Esc、左上的收起或系統返回回原頁；手機也能往下拉收起。沒有
/// 目前曲目時（佇列清空）自己收起。
///
/// 還沒有的功能不出現入口：歌詞、加入歌單、存取等級與音質、桌面的音量（還沒有
/// 音量控制）。
class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key});

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  bool _closing = false;

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    final popped = await Navigator.of(context).maybePop();
    // 播放頁是第一頁（例如直接開到 `/player`）時回首頁。
    if (!popped && mounted) {
      _closing = false;
      context.go(Destination.home.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(playbackProvider.select((state) => state?.track));
    if (track == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _close();
      });
    }
    final shown = track ?? _lastTrack;
    _lastTrack = shown;
    final theme = Theme.of(context);
    // 新封面的顏色取出來以前，背景留著上一首的。
    final cover = shown == null
        ? _cover
        : ref.watch(coverColorsProvider(shown.largestCoverUrl)).value ?? _cover;
    _cover = cover;
    final dark = theme.brightness == Brightness.dark;
    final form = FormFactor.of(context);
    final size = MediaQuery.sizeOf(context);
    final touch = form.density == Density.touch;
    final swipe =
        form.widthClass == WidthClass.narrow ||
        (touch && size.height > size.width);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 深色主題白字、淺色主題深字，狀態列的圖示也是。
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: PreservedTweenBuilder<double>(
        // 切深淺色時字和背景一起換，不會有一瞬間深字壓在深底上。
        value: dark ? 1 : 0,
        lerp: (a, b, t) => a + (b - a) * t,
        builder: (context, dark, child) => Theme(
          data: theme.copyWith(
            extensions: [
              FmpColors.onField(Brightness.light)
                  .lerp(FmpColors.onField(Brightness.dark), dark),
              context.fmpText,
              context.fmpMetrics,
            ],
          ),
          child: child!,
        ),
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
          child: Focus(
            autofocus: true,
            // 只為了收得到 Esc；Tab 不停在這裡，不然會有一站什麼都沒有。
            skipTraversal: true,
            child: Material(
              type: MaterialType.transparency,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: PlayerBackground(
                      colors: AmbientColors.of(cover, theme.brightness),
                    ),
                  ),
                  if (shown != null)
                    Positioned.fill(
                      child: swipe
                          ? PlayerSwipe(
                              track: shown,
                              tablet: form.widthClass != WidthClass.narrow,
                              topBar: _topBar(shown, touch: true),
                              onClose: _close,
                            )
                          : _Columns(
                              track: shown,
                              touch: touch,
                              topBar: _topBar(shown, touch: touch),
                            ),
                    ),
                  // 提示（例如「已複製連結」、播放失敗）浮在控制上方；手機在
                  // 音源膠囊上面，其他在視窗底部置中。它的玻璃是厚的，
                  // 用主題的顏色，不用色場上的。
                  Positioned.fill(
                    child: Theme(
                      data: theme,
                      child: ToastLayer(
                        bottom: swipe
                            ? MediaQuery.viewPaddingOf(context).bottom + 290
                            : 24,
                        stretch: form.widthClass == WidthClass.narrow,
                        touch: touch,
                        reportsFailures: false,
                      ),
                    ),
                  ),
                  if (WindowChrome.insetTrafficLights && !swipe)
                    // 紅綠燈留在左上，和頂列的按鈕對齊中線。
                    const Positioned(
                      left: 6,
                      top: 8,
                      child: TrafficLightsArea(
                        spot: Offset(8, 14),
                        child: SizedBox(width: 80, height: 40),
                      ),
                    ),
                  if (WindowChrome.captionButtons)
                    const Positioned(top: 0, right: 0, child: CaptionButtons()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Track? _lastTrack;
  List<Oklch> _cover = neutralCover;

  PlayerTopButtons _topBar(Track track, {required bool touch}) =>
      PlayerTopButtons(track: track, touch: touch, onClose: _close);
}

/// 頂列兩端的玻璃圓鈕（`.pl-top`／`.pl-dtop`）：左邊收起、右邊 ⋮；排法由
/// 各版面自己決定（手機中間是播放來源，兩欄最右是「佇列」開關）。
class PlayerTopButtons {
  const PlayerTopButtons({
    required this.track,
    required this.touch,
    required this.onClose,
  });

  final Track track;
  final bool touch;
  final VoidCallback onClose;

  Widget collapse(BuildContext context) {
    final t = context.t;
    return GlassIconButton(
      key: const Key('player-collapse'),
      icon: FmpIcons.chevD,
      tooltip: touch
          ? t.player.collapse
          : t.player.collapseShortcut(key: 'Esc'),
      onTap: onClose,
      touch: touch,
      variant: GlassVariant.clear,
    );
  }

  /// ⋮：目前這首的「更多」，M1 是曲目資訊，曲目有網址時加複製連結與在瀏覽器
  /// 開啟。
  Widget more(BuildContext context, WidgetRef ref) => Builder(
    builder: (context) => GlassIconButton(
      key: const Key('player-more'),
      icon: FmpIcons.more,
      tooltip: context.t.queue.more,
      touch: touch,
      variant: GlassVariant.clear,
      onTap: () {
        final box = context.findRenderObject()! as RenderBox;
        showTrackActions(
          context,
          ref,
          track,
          at: box.localToGlobal(box.size.bottomRight(Offset.zero)),
          actions: [
            TrackAction.trackInfo,
            if (track.url != null) ...[
              TrackAction.copyLink,
              TrackAction.openInBrowser,
            ],
          ],
        );
      },
    ),
  );

  /// 兩欄頂列的資訊鈕（`plG('info')`）：打開曲目資訊；桌面的提示寫 ⌘I。
  Widget info(BuildContext context) {
    final t = context.t;
    return GlassIconButton(
      key: const Key('player-info'),
      icon: FmpIcons.info,
      tooltip: touch
          ? t.trackInfo.title
          : t.trackInfo.titleShortcut(key: WindowChrome.shortcutLabel('I')),
      touch: touch,
      variant: GlassVariant.clear,
      onTap: () => showTrackInfo(context, track),
    );
  }
}

/// 頂列右端的「佇列」開關（`.pl-seg`，歌詞那段還沒有）：清玻璃膠囊裡一段，
/// 開著時 `--glass-press` 的底。
class _QueueToggle extends ConsumerWidget {
  const _QueueToggle({required this.touch});

  final bool touch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final colors = context.fmpColors;
    final on = ref.watch(playerQueueShownProvider);
    final (height, padding, font, icon) = touch
        ? (38.0, 16.0, 15.0, 18.0)
        : (28.0, 13.0, 13.0, 15.0);
    return Glass(
      variant: GlassVariant.clear,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Semantics(
          toggled: on,
          child: ShellButton(
            key: const Key('player-queue-toggle'),
            onTap: ref.read(playerQueueShownProvider.notifier).toggle,
            focusRadius: 999,
            builder: (context, hovered) => AnimatedContainer(
              duration: FmpMotion.fast,
              height: height,
              padding: EdgeInsets.symmetric(horizontal: padding),
              decoration: BoxDecoration(
                color: on || hovered ? colors.glassPress : null,
                borderRadius: BorderRadius.circular(height / 2),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FmpIcon(FmpIcons.queue, size: icon, color: colors.glassInk),
                  const SizedBox(width: 5),
                  Text(
                    t.player.queue,
                    style: TextStyle(
                      fontSize: font,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0,
                      color: colors.glassInk,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 播放頁的大封面：正方形、圓角 14、浮起的陰影，邊長是 [maxSize] 和放得下的
/// 空間裡較小的。用插件給的大圖，沒有就用縮圖。
class PlayerCover extends StatelessWidget {
  const PlayerCover({super.key, required this.track, required this.maxSize});

  /// 插件給的大圖是 720，兩倍螢幕上再大就糊了（根目錄 `DESIGN.md` 5.1）。
  static const largest = 360.0;

  final Track track;
  final double maxSize;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxSize, maxHeight: maxSize),
    child: AspectRatio(
      aspectRatio: 1,
      child: LayoutBuilder(
        builder: (context, box) {
          final size = box.maxWidth;
          if (size < 1) return const SizedBox.shrink();
          final radius = context.fmpMetrics.radii.coverLarge;
          final dark = Theme.of(context).brightness == Brightness.dark;
          return DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              boxShadow: [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, dark ? .55 : .4),
                  offset: Offset(0, dark ? 26 : 24),
                  blurRadius: dark ? 54 : 44,
                  spreadRadius: dark ? -16 : -18,
                ),
              ],
            ),
            child: Cover(
              url: track.largestCoverUrl,
              size: size,
              radius: radius,
              crossFade: true,
            ),
          );
        },
      ),
    ),
  );
}

/// 曲名（最多兩行）與作者。
class PlayerTitle extends StatelessWidget {
  const PlayerTitle({super.key, required this.track, required this.touch});

  final Track track;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          track.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: context.fmpText.title2.copyWith(
            fontSize: touch ? 22 : 21,
            height: touch ? 28 / 22 : 27 / 21,
            fontWeight: FontWeight.w700,
            color: colors.label,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          track.author,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: touch ? 17 : 15,
            height: touch ? 22 / 17 : 20 / 15,
            letterSpacing: 0,
            color: colors.label2,
          ),
        ),
      ],
    );
  }
}

/// 兩欄（桌面、窄視窗、平板橫向）：左欄佔 46%，封面、曲名作者、音源膠囊、進度、
/// 控制在裡面置中；右欄佇列。關掉佇列時左欄移到中間。
class _Columns extends ConsumerWidget {
  const _Columns({
    required this.track,
    required this.touch,
    required this.topBar,
  });

  final Track track;
  final bool touch;
  final PlayerTopButtons topBar;

  static const _barHeight = 58.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final media = MediaQuery.of(context);
    final width = media.size.width;
    final queueShown = ref.watch(playerQueueShownProvider);
    final leftWidth = width * .46;
    final barTop = touch ? media.viewPadding.top : 0.0;
    final top = barTop + _barHeight;
    final bottom = math.max(24.0, media.viewPadding.bottom);
    final page = Stack(
      children: [
        AnimatedPositioned(
          // 減少動態效果時直接到位（`DESIGN.md`〈動態〉）。
          duration: FmpMotion.reduced(context)
              ? Duration.zero
              : FmpMotion.morph,
          curve: FmpMotion.morphCurve,
          left: queueShown ? 0 : (width - leftWidth) / 2,
          top: top,
          bottom: bottom,
          width: leftWidth,
          child: Center(
            child: _NowColumn(
              track: track,
              touch: touch,
              maxCover: math.min(PlayerCover.largest, width * .38),
            ),
          ),
        ),
        if (queueShown)
          Positioned(
            left: leftWidth,
            right: 40,
            top: top,
            bottom: 0,
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: PlayerQueue(column: true, touch: touch),
              ),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          top: barTop,
          height: _barHeight,
          child: Padding(
            padding: EdgeInsets.only(
              left: WindowChrome.insetTrafficLights ? 82 : 16,
              right: 16 + WindowChrome.captionButtonsWidth,
            ),
            child: Row(
              children: [
                topBar.collapse(context),
                const SizedBox(width: 14),
                const Expanded(child: PlayerContext(inline: true)),
                const SizedBox(width: 14),
                topBar.info(context),
                const SizedBox(width: 8),
                topBar.more(context, ref),
                const SizedBox(width: 8),
                _QueueToggle(touch: touch),
              ],
            ),
          ),
        ),
      ],
    );
    return touch ? page : WindowDragArea(height: 50, child: page);
  }
}

/// 兩欄的左欄。高度不夠時先縮封面，再縮間距，控制鈕一直看得到。
class _NowColumn extends StatelessWidget {
  const _NowColumn({
    required this.track,
    required this.touch,
    required this.maxCover,
  });

  final Track track;
  final bool touch;
  final double maxCover;

  /// 控制列左右各比上面的內容寬這麼多，圖示才和封面兩側對齊。
  static const _outset = 8.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final density = PlayerDensity(touch: touch);
      // 600 高（視窗約 680）以上照原本的間距，440 以下剩六成。
      final room = ((box.maxHeight - 440) / 160).clamp(0.0, 1.0);
      double gap(double full) => full * (.6 + .4 * room);
      Widget inset(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: _outset),
        child: child,
      );
      return SizedBox(
        width: math.min(
          math.max(340, maxCover) + 2 * _outset,
          box.maxWidth - 32,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(height: 14 * room),
            Flexible(
              child: inset(PlayerCover(track: track, maxSize: maxCover)),
            ),
            SizedBox(height: gap(24)),
            inset(PlayerTitle(track: track, touch: touch)),
            // 觸控時音源膠囊的點擊區往上多一截，從這段間距扣掉。
            SizedBox(
              height: math.max(
                0,
                gap(14) - SignatureCapsule.touchOverhangOf(density),
              ),
            ),
            inset(SignatureCapsule(density: density)),
            SizedBox(height: touch ? 4 : gap(11)),
            inset(PlayerProgress(density: density)),
            SizedBox(height: gap(10)),
            PlayerControls(density: density),
            SizedBox(height: 14 * room),
          ],
        ),
      );
    },
  );
}
