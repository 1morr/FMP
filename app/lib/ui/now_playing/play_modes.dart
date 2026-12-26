import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 循環的名字：不循環時是「循環」，開著時寫是哪一種。
String repeatLabel(Translations t, Repeat mode) => switch (mode) {
  Repeat.off => t.playMode.repeat.off,
  Repeat.all => t.playMode.repeat.all,
  Repeat.one => t.playMode.repeat.one,
};

/// 循環的圖示：單曲循環是帶 1 的那個。
FmpIcons repeatIcon(Repeat mode) =>
    mode == Repeat.one ? FmpIcons.repeat1 : FmpIcons.repeat;

/// 播放膠囊的隨機或循環圖示鈕（`.transport .ibtn`）：開著用強調色，下面
/// 一個 4 的點（同播放頁 `.pl-dctl .ibtn.on`），沒有強調色時也分得出來。
class PlayModeIconButton extends ConsumerWidget {
  const PlayModeIconButton.shuffle({super.key, required this.touch})
    : _shuffle = true;

  const PlayModeIconButton.repeat({super.key, required this.touch})
    : _shuffle = false;

  final bool _shuffle;

  /// 平板：44 見方、圖示 22；滑鼠 32、圖示 18。
  final bool touch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final colors = context.fmpColors;
    final controller = ref.read(queueProvider.notifier);
    final FmpIcons icon;
    final String label;
    final bool on;
    final VoidCallback onTap;
    if (_shuffle) {
      on = ref.watch(queueProvider.select((queue) => queue.shuffled));
      (icon, label, onTap) = (
        FmpIcons.shuffle,
        t.playMode.shuffle,
        controller.toggleShuffle,
      );
    } else {
      final repeat = ref.watch(queueProvider.select((queue) => queue.repeat));
      on = repeat != Repeat.off;
      (icon, label, onTap) = (
        repeatIcon(repeat),
        repeatLabel(t, repeat),
        controller.cycleRepeat,
      );
    }
    final size = touch ? 44.0 : 32.0;
    final color = on ? colors.accent : colors.glassInk;
    return Semantics(
      toggled: on,
      child: ShellButton(
        onTap: onTap,
        tooltip: label,
        label: label,
        focusRadius: 999,
        pressScale: FmpMotion.iconPressScale,
        builder: (context, hovered) => AnimatedContainer(
          duration: FmpMotion.fast,
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: hovered ? colors.glassPress : null,
            shape: BoxShape.circle,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              FmpIcon(icon, size: touch ? 22 : 18, color: color),
              if (on)
                Positioned(
                  bottom: touch ? 6 : 2,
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
  }
}
