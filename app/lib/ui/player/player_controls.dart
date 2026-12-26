import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/format.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/now_playing/now_playing.dart';
import 'package:fmp/ui/now_playing/play_modes.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/track_info/track_info.dart';
import 'package:material_ui/material_ui.dart';

/// 播放頁裡跟密度走的尺寸：[touch] 是手機與平板，否則是桌面與窄視窗。
@immutable
class PlayerDensity {
  const PlayerDensity({required this.touch});

  final bool touch;

  /// 進度條的點擊區；條畫在正中間。
  double get seekHeight => touch ? 44 : 28;

  /// 時間那一行離點擊區上緣多遠：疊在點擊區的下半截上。
  double get timeTop => touch ? 33 : 24;
  double get controlsHeight => touch ? 76 : 62;
  double get button => touch ? 58 : 48;
  double get bigButton => touch ? 76 : 62;
  double get icon => touch ? 35 : 29;
  double get bigIcon => touch ? 48 : 41;
  double get modeIcon => touch ? 24 : 21;
  double get signatureHeight => touch ? 32 : 30;
}

/// 進度條：可以點或拖到某個位置（seek），拖動時時間跟著手指、放開才跳過去；
/// 滑鼠移上去或拖動時條變粗。下面左邊是位置、右邊是剩下的時間（「-2:33」）。
/// 長度不知道時不能拖。
class PlayerProgress extends ConsumerStatefulWidget {
  const PlayerProgress({super.key, required this.density});

  final PlayerDensity density;

  @override
  ConsumerState<PlayerProgress> createState() => _PlayerProgressState();
}

class _PlayerProgressState extends ConsumerState<PlayerProgress> {
  /// 拖動中的位置（0–1）；沒在拖是 null。
  double? _dragging;
  bool _hovered = false;

  double _fraction(Offset local, double width) => seekFraction(local.dx, width);

  void _seek(double fraction, Duration duration) =>
      ref.read(playbackProvider.notifier).seek(durationAt(fraction, duration));

  @override
  void initState() {
    super.initState();
    // 換了一首：拖到一半的不算數（手勢跟著拆掉，不會再收到放開）。
    ref.listenManual(playbackProvider.select((state) => state?.track.ref), (
      _,
      _,
    ) {
      if (_dragging != null) setState(() => _dragging = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final colors = context.fmpColors;
    final density = widget.density;
    final state = ref.watch(playbackProvider);
    final duration = state?.effectiveDuration;
    final canSeek = duration != null && duration > Duration.zero;
    final position = state?.position ?? Duration.zero;
    final shown = switch ((_dragging, duration)) {
      (final f?, final d?) => durationAt(f, d),
      _ => position,
    };
    final fraction = canSeek
        ? (shown.inMicroseconds / duration.inMicroseconds).clamp(0.0, 1.0)
        : 0.0;
    final thick = canSeek && (_hovered || _dragging != null);
    final timeStyle = TextStyle(
      fontSize: 12,
      height: 16 / 12,
      letterSpacing: 0,
      color: colors.label2,
    ).tabular;
    final bar = LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        return MouseRegion(
          cursor: canSeek ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: canSeek
                ? (details) =>
                      _seek(_fraction(details.localPosition, width), duration)
                : null,
            onHorizontalDragStart: canSeek
                ? (details) => setState(
                    () => _dragging = _fraction(details.localPosition, width),
                  )
                : null,
            onHorizontalDragUpdate: canSeek
                ? (details) => setState(
                    () => _dragging = _fraction(details.localPosition, width),
                  )
                : null,
            onHorizontalDragEnd: canSeek
                ? (_) {
                    final f = _dragging;
                    setState(() => _dragging = null);
                    if (f != null) _seek(f, duration);
                  }
                : null,
            onHorizontalDragCancel: () => setState(() => _dragging = null),
            child: SizedBox(
              height: density.seekHeight,
              child: PreservedTweenBuilder<double>(
                value: thick ? 9 : 5,
                lerp: (a, b, t) => a + (b - a) * t,
                duration: FmpMotion.fast,
                builder: (context, height, _) => CustomPaint(
                  painter: _BarPainter(
                    fraction: fraction,
                    height: height,
                    track: colors.fill2,
                    played: colors.label,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    return Semantics(
      key: const Key('player-progress'),
      slider: true,
      label: t.player.progress,
      value: formatDuration(shown),
      increasedValue: canSeek
          ? formatDuration(clampPosition(shown + seekStep, duration))
          : null,
      decreasedValue: canSeek
          ? formatDuration(clampPosition(shown - seekStep, duration))
          : null,
      onIncrease: canSeek
          ? () => ref
                .read(playbackProvider.notifier)
                .seek(clampPosition(position + seekStep, duration))
          : null,
      onDecrease: canSeek
          ? () => ref
                .read(playbackProvider.notifier)
                .seek(clampPosition(position - seekStep, duration))
          : null,
      child: SizedBox(
        height: density.timeTop + 16,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: density.seekHeight,
              child: bar,
            ),
            Positioned(
              top: density.timeTop,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: Row(
                    children: [
                      Text(formatDuration(shown), style: timeStyle),
                      const Spacer(),
                      if (canSeek)
                        Text(
                          '-${formatDuration(duration - shown)}',
                          style: timeStyle,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({
    required this.fraction,
    required this.height,
    required this.track,
    required this.played,
  });

  final double fraction;
  final double height;
  final Color track;
  final Color played;

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Rect.fromLTWH(
      0,
      (size.height - height) / 2,
      size.width,
      height,
    );
    canvas
      ..save()
      ..clipRRect(RRect.fromRectAndRadius(whole, Radius.circular(height / 2)))
      ..drawRect(whole, Paint()..color = track)
      ..drawRect(
        Rect.fromLTWH(0, whole.top, size.width * fraction, height),
        Paint()..color = played,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_BarPainter old) =>
      old.fraction != fraction ||
      old.height != height ||
      old.track != track ||
      old.played != played;
}

/// 控制列（`.pl-ctl`／`.pl-dctl`）：隨機、上一首、播放／暫停、下一首、循環，
/// 兩端對齊。隨機、循環開著時較亮並在下方加一個點；沒有上一首、下一首時
/// 停用（40% 透明）。
class PlayerControls extends ConsumerWidget {
  const PlayerControls({super.key, required this.density});

  final PlayerDensity density;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final colors = context.fmpColors;
    final playing = ref.watch(
      playbackProvider.select((state) => state?.playing ?? false),
    );
    final (shuffled, repeat) = ref.watch(
      queueProvider.select((queue) => (queue.shuffled, queue.repeat)),
    );
    final skip = ref.watch(skipAvailableProvider);
    final queue = ref.read(queueProvider.notifier);
    final d = density;
    return SizedBox(
      height: d.controlsHeight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _ControlButton(
            key: const Key('player-shuffle'),
            icon: FmpIcons.shuffle,
            label: t.playMode.shuffle,
            size: d.button,
            iconSize: d.modeIcon,
            color: shuffled ? colors.label : colors.label2,
            on: shuffled,
            onTap: queue.toggleShuffle,
          ),
          _ControlButton(
            key: const Key('player-previous'),
            icon: FmpIcons.prev,
            label: t.nowPlaying.previous,
            size: d.button,
            iconSize: d.icon,
            color: colors.label,
            onTap: skip.previous ? queue.previous : null,
          ),
          _ControlButton(
            key: const Key('player-play'),
            icon: playing ? FmpIcons.pause : FmpIcons.play,
            label: playing ? t.nowPlaying.pause : t.nowPlaying.play,
            size: d.bigButton,
            iconSize: d.bigIcon,
            color: colors.label,
            onTap: () => ref.read(playbackProvider.notifier).playPause(),
          ),
          _ControlButton(
            key: const Key('player-next'),
            icon: FmpIcons.next,
            label: t.nowPlaying.next,
            size: d.button,
            iconSize: d.icon,
            color: colors.label,
            onTap: skip.next ? queue.next : null,
          ),
          _ControlButton(
            key: const Key('player-repeat'),
            icon: repeatIcon(repeat),
            label: repeatLabel(t, repeat),
            size: d.button,
            iconSize: d.modeIcon,
            color: repeat != Repeat.off ? colors.label : colors.label2,
            on: repeat != Repeat.off,
            onTap: queue.cycleRepeat,
          ),
        ],
      ),
    );
  }
}

/// 色場上的圓形圖示鈕（`.pl-ctl .ibtn`）：滑過時 `--fill` 的圓底，鍵盤選得到。
class _ControlButton extends StatelessWidget {
  const _ControlButton({
    super.key,
    required this.icon,
    required this.label,
    required this.size,
    required this.iconSize,
    required this.color,
    required this.onTap,
    this.on,
  });

  final FmpIcons icon;
  final String label;
  final double size;
  final double iconSize;
  final Color color;
  final VoidCallback? onTap;

  /// 開關鈕（隨機、循環）開著沒有；一般的鈕是 null。
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final enabled = onTap != null;
    Widget button = ShellButton(
      onTap: onTap,
      tooltip: label,
      label: label,
      focusRadius: 999,
      pressScale: FmpMotion.iconPressScale,
      builder: (context, hovered) => Opacity(
        opacity: enabled ? 1 : .4,
        child: AnimatedContainer(
          duration: FmpMotion.fast,
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: hovered && enabled ? colors.fill : null,
            shape: BoxShape.circle,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              FmpIcon(icon, size: iconSize, color: color),
              if (on ?? false)
                Positioned(
                  bottom: 7,
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (on != null) button = Semantics(toggled: on, child: button);
    return button;
  }
}

/// 音源膠囊（`.pl-sig`，`DESIGN.md`〈播放頁音源膠囊〉）：清玻璃，音源符號加
/// 全名；點它（或鍵盤選到按 Enter）打開曲目資訊。存取等級與音質在 M2。
///
/// 觸控時點擊區補到 44（`DESIGN.md`〈無障礙〉）：看得到的膠囊 32 高、靠在點擊區
/// 底邊，多出來的 [touchOverhangOf] 在膠囊上方（下方緊接進度條的點擊區）。
class SignatureCapsule extends ConsumerWidget {
  const SignatureCapsule({super.key, required this.density});

  final PlayerDensity density;

  /// 觸控時點擊區比看得到的膠囊高出來、在膠囊上方的那截；排版時從上面的間距
  /// 扣掉。
  static double touchOverhangOf(PlayerDensity density) =>
      density.touch ? 44 - density.signatureHeight : 0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playbackProvider.select((state) => state?.track));
    if (track == null) return const SizedBox.shrink();
    final pluginId = track.ref.pluginId;
    final name = ref.watch(pluginManifestProvider(pluginId))?.name ?? pluginId;
    final capsule = Glass(
      variant: GlassVariant.clear,
      child: SizedBox(
        height: density.signatureHeight,
        child: Padding(
          padding: const EdgeInsets.only(left: 10, right: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SourceMarkIcon(pluginId: pluginId, size: 14),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0,
                    color: context.fmpColors.label,
                  ),
                ),
              ),
              const SizedBox(width: 7),
              FmpIcon(FmpIcons.chevR, size: 13, color: context.fmpColors.label),
            ],
          ),
        ),
      ),
    );
    final overhang = touchOverhangOf(density);
    return ShellButton(
      key: const Key('player-signature'),
      onTap: () => showTrackInfo(context, track),
      label: context.t.player.sourceInfo(name: name),
      focusRadius: 999,
      builder: (context, _) => ExcludeSemantics(
        child: overhang == 0
            ? capsule
            : Padding(
                padding: EdgeInsets.only(top: overhang),
                child: capsule,
              ),
      ),
    );
  }
}

/// 頂列的播放來源：「佇列 · 第 6 / 64 首」與下一首；臨時播放時是「臨時播放」
/// 與回到佇列第幾首。手機兩行置中；[inline] 是兩欄的頂列，排成一行靠左。
class PlayerContext extends ConsumerWidget {
  const PlayerContext({super.key, this.inline = false});

  final bool inline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final colors = context.fmpColors;
    final queue = ref.watch(queueProvider);
    final temporary = ref.watch(temporaryPlayProvider);
    final current = queue.currentIndex;
    final String title;
    final String? detail;
    if (temporary != null) {
      title = t.player.context.temporary;
      detail = current == null
          ? t.player.context.stopsAfter
          : t.player.context.returnsTo(number: current + 1);
    } else if (current != null) {
      title = t.player.context.queue(
        number: current + 1,
        total: queue.entries.length,
      );
      detail = switch (queue.upcoming) {
        final next? => t.player.context.next(title: next.track.title),
        null => null,
      };
    } else {
      title = t.player.queue;
      detail = null;
    }
    final align = inline ? TextAlign.start : TextAlign.center;
    final first = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: align,
      style: TextStyle(
        fontSize: 13,
        height: 17 / 13,
        fontWeight: FontWeight.w700,
        letterSpacing: 0,
        color: colors.label,
      ).tabular,
    );
    final second = detail == null
        ? null
        : Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: align,
            style: TextStyle(
              fontSize: inline ? 13 : 12,
              height: inline ? 17 / 13 : 16 / 12,
              letterSpacing: 0,
              color: colors.label2,
            ),
          );
    if (inline) {
      return Row(
        children: [
          first,
          if (second != null) ...[
            const SizedBox(width: 13),
            Expanded(child: second),
          ],
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [first, ?second],
    );
  }
}
