import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 桌面與平板的浮動動作列（`.srh-dact`）：「已選擇 n 首｜下一首播放｜加入
/// 佇列｜×」，玻璃膠囊、在內容欄置中。
class SelectionActionBar extends StatelessWidget {
  const SelectionActionBar({
    super.key,
    required this.count,
    required this.onAction,
    required this.onClear,
  });

  final int count;
  final ValueChanged<TrackAction> onAction;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    Widget action(FmpIcons icon, String label, TrackAction value) =>
        ShellButton(
          onTap: () => onAction(value),
          label: label,
          focusRadius: 999,
          // 觸控的點擊區上下補到 44，剛好是整條玻璃的高。
          hitPadding: touch ? const EdgeInsets.symmetric(vertical: 6) : null,
          builder: (context, hovered) => Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: hovered ? colors.glassPress : null,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FmpIcon(icon, size: 16, color: colors.glassInk),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0,
                    color: colors.glassInk,
                  ),
                ),
              ],
            ),
          ),
        );
    return Glass(
      radius: 22,
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.only(left: 16, right: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                t.search.selection.selected(count: count),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                  color: colors.glassInk,
                ),
              ),
              const SizedBox(width: 10),
              action(
                FmpIcons.nextUp,
                t.queue.actions.playNext,
                TrackAction.playNext,
              ),
              const SizedBox(width: 2),
              action(
                FmpIcons.queue,
                t.queue.actions.addToQueue,
                TrackAction.addToQueue,
              ),
              Container(
                width: 1,
                height: 20,
                margin: const EdgeInsets.symmetric(horizontal: 6),
                color: colors.glassInk.withValues(alpha: .14),
              ),
              PlainIconButton(
                icon: FmpIcons.close,
                tooltip: t.search.selection.clear,
                // 觸控的點擊區 44（`DESIGN.md`〈無障礙〉），滑鼠照稿 32。
                size: touch ? 44 : 32,
                focusable: true,
                onTap: onClear,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
