import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/glass/glass_flex.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/router.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/format.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/now_playing/now_playing.dart';
import 'package:fmp/ui/now_playing/play_modes.dart';
import 'package:fmp/ui/now_playing/queue_button.dart';
import 'package:fmp/ui/now_playing/spine.dart';
import 'package:fmp/ui/now_playing/volume_button.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/smooth_progress.dart';
import 'package:fmp/ui/player/player_transition.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// 桌面與中寬度的播放膠囊（`.transport`，`docs/design/DESIGN.md`〈桌面〉
/// 〈中寬度〉）：玻璃膠囊本身是書脊式進度條；三欄，左邊封面、標題、音源符號
/// ＋作者（點了打開播放頁），中間隨機、上一首、播放、下一首、循環，右邊
/// 時間、喇叭鈕與佇列鈕。放不下時收掉時間；再窄（中寬度叫出佇列面板時）中間往
/// 右靠，還不夠就依序收掉隨機與循環（播放頁也有）、佇列鈕（面板已經開著）、
/// 上一首、下一首、封面，平板最窄時連播放也收；曲名一直都在。下一首起的幾樣
/// 只在中寬度的面板旁邊才會收到，那時點外面關面板的那一層蓋在膠囊上，本來就
/// 點不到。歌詞還沒有，不出現入口。
///
/// 滑鼠版（[touch] 是假）可以改進度：點或拖膠囊的空白處、拖折線，放開才
/// 跳過去。滑鼠移到空白處時游標變成左右箭頭、折線加粗、滑鼠的位置畫一條淡
/// 刻線，膠囊上方浮出那個位置的時間（2026-11-19 擁有者選的樣子）。平板照
/// 手機的迷你播放器只顯示。
class TransportBar extends ConsumerStatefulWidget {
  const TransportBar({
    super.key,
    required this.state,
    required this.touch,
    required this.queueShown,
    required this.onQueue,
  });

  /// 最寬多少；更寬的視窗裡置中（決定 0143）。
  static const maxWidth = 1080.0;

  /// 平板版（`.transport.touch`）的高度；滑鼠版 64。
  static double heightOf({required bool touch}) => touch ? 68 : 64;

  final PlaybackState state;

  /// 平板：高 68、封面 48、播放 50，手機字級。
  final bool touch;

  /// 佇列面板開著沒有，與開關它的鈕。
  final bool queueShown;
  final VoidCallback onQueue;

  @override
  ConsumerState<TransportBar> createState() => _TransportBarState();
}

class _TransportBarState extends ConsumerState<TransportBar> {
  /// 滑鼠在空白處的位置（0–1）；不在是 null。
  double? _hover;

  /// 拖動中的位置（0–1）；沒在拖是 null。
  double? _drag;

  Duration? get _duration {
    final duration = widget.state.effectiveDuration;
    return duration != null && duration > Duration.zero ? duration : null;
  }

  /// 左邊（封面與曲名）至少留這麼寬，曲名才讀得到幾個字。
  static const _infoWidth = 160.0;

  /// 曲名最少留這麼寬（三個字上下）；再少就收掉下一首、封面、播放。
  static const _minTitle = 40.0;
  static const _gap = 14.0;
  static const _buttonGap = 6.0;

  double _fraction(Offset local, double width) => seekFraction(local.dx, width);

  @override
  void didUpdateWidget(TransportBar old) {
    super.didUpdateWidget(old);
    // 換了一首：拖到一半的不算數（手勢跟著拆掉，不會再收到放開）。
    if (old.state.track.ref != widget.state.track.ref) {
      _drag = null;
      _hover = null;
    }
  }

  void _seek(double fraction) {
    final duration = _duration;
    if (duration == null) return;
    ref.read(playbackProvider.notifier).seek(durationAt(fraction, duration));
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final touch = widget.touch;
    final track = state.track;
    final height = TransportBar.heightOf(touch: touch);
    final seekable = !touch && _duration != null;
    // 螢幕閱讀器調進度一次 [seekStep]（同播放頁的進度條）。
    final forward = clampPosition(state.position + seekStep, _duration);
    final back = clampPosition(state.position - seekStep, _duration);
    final hint = _drag ?? _hover;
    final glass = Glass(
      // 玻璃裡的顏色會跟著底下的亮暗換，所以在裡面才讀。
      child: Builder(
        builder: (context) {
          final colors = context.fmpColors;
          final text = context.fmpText;
          final title = text.body.copyWith(
            fontSize: touch ? 15 : 13,
            height: touch ? 19 / 15 : null,
            fontWeight: FontWeight.w600,
            letterSpacing: 0,
            color: colors.glassInk,
          );
          final sub = text.sub.copyWith(
            fontSize: touch ? 13 : 12,
            height: touch ? 17 / 13 : null,
            letterSpacing: 0,
            color: colors.glassInk2,
          );
          Widget info({required bool showCover}) => ShellButton(
            key: const Key('transport-open'),
            onTap: () => context.push(playerPath),
            tapHint: context.t.player.open,
            focusRadius: 10,
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showCover) ...[
                  FlyingCover(
                    inPlayer: false,
                    child: Cover(
                      url: track.coverUrl,
                      size: touch ? 48 : 44,
                      radius: 10,
                      crossFade: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: title,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SourceMarkIcon(
                            pluginId: track.ref.pluginId,
                            size: touch ? 15 : 14,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              track.author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: sub,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
          return SizedBox(
            height: height,
            child: LayoutBuilder(
              builder: (context, box) {
                final width = box.maxWidth;
                final padding = EdgeInsets.only(
                  left: 10,
                  right: touch ? 12 : 18,
                );
                // 封面與曲名、間距、中間的按鈕要分的寬度。
                final room = width - padding.horizontal - _gap;
                final cover = (touch ? 48.0 : 44.0) + 12;
                final play = touch ? 50.0 : 38.0;
                final button = (touch ? 44.0 : 32.0) + _buttonGap;
                return PreservedTweenBuilder<double>(
                  value: room - play - 4 * button >= _infoWidth ? 1 : 0,
                  lerp: (a, b, t) => a + (b - a) * t,
                  builder: (context, shown, _) {
                    // 收到一半時膠囊可能還在變窄：剩多少地方就最多畫多少。
                    final modes = math
                        .min(
                          shown,
                          (room - play - 2 * button - cover) / (2 * button),
                        )
                        .clamp(0.0, 1.0);
                    final previous = width >= 420;
                    final next = room - play - button >= cover + _minTitle;
                    final showCover = next || room - play >= cover + _minTitle;
                    final showPlay = room - play >= _minTitle;
                    final controls =
                        (showPlay ? play : 0) +
                        ((previous ? 1 : 0) + (next ? 1 : 0) + 2 * modes) *
                            button;
                    // 平常中間的按鈕置中；左邊不到 [_infoWidth] 時往右靠。
                    final infoWidth = math.max(
                      (room - _gap - controls) / 2,
                      (room - controls).clamp(0.0, _infoWidth),
                    );
                    return Stack(
                      children: [
                        Positioned.fill(
                          child: SmoothProgress(
                            width: width,
                            builder: (context, value) => Spine(
                              progress: value,
                              drag: _drag,
                              hovered: hint != null,
                              hint: _hover != null && _drag == null
                                  ? _hover
                                  : null,
                            ),
                          ),
                        ),
                        // 空白處：內容沒接住的點擊、拖動與滑鼠移動落到這一層。
                        // 螢幕閱讀器把這一層當成進度滑桿（同播放頁的進度條），不是
                        // 一塊沒有名字的點擊區；鍵盤用 ←／→（`PlaybackShortcuts`）。
                        if (seekable)
                          Positioned.fill(
                            child: Semantics(
                              container: true,
                              slider: true,
                              label: context.t.player.progress,
                              value: formatDuration(state.position),
                              increasedValue: formatDuration(forward),
                              decreasedValue: formatDuration(back),
                              onIncrease: () => ref
                                  .read(playbackProvider.notifier)
                                  .seek(forward),
                              onDecrease: () => ref
                                  .read(playbackProvider.notifier)
                                  .seek(back),
                              child: MouseRegion(
                                key: const Key('transport-seek'),
                                cursor: SystemMouseCursors.resizeLeftRight,
                                onHover: (event) => setState(
                                  () => _hover = _fraction(
                                    event.localPosition,
                                    width,
                                  ),
                                ),
                                onExit: (_) => setState(() => _hover = null),
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  excludeFromSemantics: true,
                                  onTapUp: (details) => _seek(
                                    _fraction(details.localPosition, width),
                                  ),
                                  onHorizontalDragStart: (details) => setState(
                                    () => _drag = _fraction(
                                      details.localPosition,
                                      width,
                                    ),
                                  ),
                                  onHorizontalDragUpdate: (details) => setState(
                                    () => _drag = _fraction(
                                      details.localPosition,
                                      width,
                                    ),
                                  ),
                                  onHorizontalDragEnd: (_) {
                                    final f = _drag;
                                    setState(() => _drag = null);
                                    if (f != null) _seek(f);
                                  },
                                  onHorizontalDragCancel: () =>
                                      setState(() => _drag = null),
                                ),
                              ),
                            ),
                          ),
                        // 拖進度經過按鈕時，按鈕不亮、不跳提示，喇叭也不打開：
                        // 畫面上只有時間泡泡。
                        IgnorePointer(
                          key: const Key('transport-controls'),
                          ignoring: _drag != null,
                          child: Padding(
                            padding: padding,
                            child: Row(
                              children: [
                                SizedBox(
                                  width: infoWidth,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: info(showCover: showCover),
                                  ),
                                ),
                                const SizedBox(width: _gap),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (modes > 0)
                                      _Shrinking(
                                        shown: modes,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            right: _buttonGap,
                                          ),
                                          child: PlayModeIconButton.shuffle(
                                            touch: touch,
                                          ),
                                        ),
                                      ),
                                    // 很窄時（中寬度叫出面板）留位置給曲名。
                                    if (previous) ...[
                                      SkipButton(
                                        forward: false,
                                        size: touch ? 44 : 32,
                                        iconSize: 20,
                                      ),
                                      const SizedBox(width: _buttonGap),
                                    ],
                                    if (showPlay)
                                      PlayPauseButton(
                                        playing: state.playing,
                                        loading:
                                            nowStateOf(state.status) ==
                                            NowState.loading,
                                        size: touch ? 50 : 38,
                                        iconSize: 24,
                                      ),
                                    if (next) ...[
                                      const SizedBox(width: _buttonGap),
                                      SkipButton(
                                        forward: true,
                                        size: touch ? 44 : 32,
                                        iconSize: 20,
                                      ),
                                    ],
                                    if (modes > 0)
                                      _Shrinking(
                                        shown: modes,
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            left: _buttonGap,
                                          ),
                                          child: PlayModeIconButton.repeat(
                                            touch: touch,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                Expanded(
                                  child: _End(
                                    time: playbackTime(state),
                                    touch: touch,
                                    queue: box.maxWidth < 460
                                        ? null
                                        : QueueButton(
                                            on: widget.queueShown,
                                            touch: touch,
                                            onTap: widget.onQueue,
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          );
        },
      ),
    );
    // 自成一個語意節點，螢幕閱讀器不把它和頁面的字併在一起。
    return Semantics(
      container: true,
      child: GlassFlex(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            VolumeEdge(child: PlayerCapsule(child: glass)),
            if (hint != null && _duration != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: _TimeBubble(
                    at: hint,
                    time: formatDuration(durationAt(hint, _duration!)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 右端：時間、喇叭鈕與佇列鈕。放不下時先不寫時間（長片的時間有十幾個字）。
class _End extends StatelessWidget {
  const _End({required this.time, required this.touch, required this.queue});

  final String time;
  final bool touch;
  final Widget? queue;

  static const _left = 14.0;
  static const _right = 6.0;

  /// 喇叭鈕與它右邊的間隔。
  static const _volume = VolumeButton.size + FmpSpace.s1;

  @override
  Widget build(BuildContext context) {
    final style = context.fmpText.cap
        .copyWith(
          fontSize: touch ? 12 : 11,
          letterSpacing: 0,
          color: context.fmpColors.glassInk2,
        )
        .tabular;
    final painter = TextPainter(
      text: TextSpan(
        text: time,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final needed =
        painter.width.ceilToDouble() +
        _left +
        _right +
        (queue == null ? 0 : QueueButton.sizeOf(touch: touch)) +
        (touch || queue == null ? 0 : _volume);
    painter.dispose();
    return LayoutBuilder(
      builder: (context, box) => Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (box.maxWidth >= needed)
            IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.only(left: _left, right: _right),
                child: Text(time, maxLines: 1, style: style),
              ),
            ),
          // 手機與平板用機身的按鍵（決定 0149）。
          if (!touch &&
              queue != null &&
              box.maxWidth >= _volume + QueueButton.sizeOf(touch: touch)) ...[
            const VolumeButton(),
            const SizedBox(width: FmpSpace.s1),
          ],
          // 面板的過場途中膠囊還在變窄，擠不下就先不畫。
          if (box.maxWidth >= QueueButton.sizeOf(touch: touch)) ?queue,
        ],
      ),
    );
  }
}

/// 收掉或叫回的途中，[child] 淡出並讓出寬度（[shown] 1 是整個在）。
class _Shrinking extends StatelessWidget {
  const _Shrinking({required this.shown, required this.child});

  final double shown;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    widthFactor: shown,
    heightFactor: 1,
    child: Opacity(opacity: shown, child: child),
  );
}

/// 膠囊上方 6 的小玻璃泡泡，寫滑鼠位置（或拖到的位置）的時間；水平置中在
/// 那個位置，不超出膠囊兩端。
class _TimeBubble extends StatelessWidget {
  const _TimeBubble({required this.at, required this.time});

  final double at;
  final String time;

  static const _height = 26.0;
  static const _width = 56.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final left = (box.maxWidth * at - _width / 2).clamp(
          0.0,
          box.maxWidth - _width,
        );
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              key: const Key('transport-seek-time'),
              left: left,
              top: -6 - _height,
              width: _width,
              height: _height,
              child: Glass(
                // 字色在玻璃裡面取，才會跟著底下的亮暗換。
                child: Builder(
                  builder: (context) => Center(
                    child: Text(
                      time,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0,
                        color: context.fmpColors.glassInk,
                      ).tabular,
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
