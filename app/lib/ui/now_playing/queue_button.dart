import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 播放列最右邊的佇列鈕：開關右側面板。[on] 是面板開著。
class QueueButton extends StatelessWidget {
  const QueueButton({
    super.key,
    required this.on,
    required this.touch,
    required this.onTap,
  });

  final bool on;
  final bool touch;
  final VoidCallback onTap;

  /// 點擊區；看得到的圓底一律 32。
  static double sizeOf({required bool touch}) => touch ? 44 : _shown;
  static const _shown = 32.0;

  @override
  Widget build(BuildContext context) {
    final label = context.t.shell.panel.queue;
    return Semantics(
      toggled: on,
      child: ShellButton(
        key: const Key('queue-button'),
        tooltip: label,
        label: label,
        focusRadius: 999,
        hitPadding: EdgeInsets.all((sizeOf(touch: touch) - _shown) / 2),
        onTap: onTap,
        builder: (context, hovered) {
          final colors = context.fmpColors;
          final press = colors.glassPress;
          return AnimatedContainer(
            duration: FmpMotion.fast,
            width: _shown,
            height: _shown,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: press.withValues(
                alpha: on
                    ? press.a
                    : hovered
                    ? press.a / 2
                    : 0,
              ),
              shape: BoxShape.circle,
            ),
            child: FmpIcon(FmpIcons.queue, size: 18, color: colors.glassInk),
          );
        },
      ),
    );
  }
}
