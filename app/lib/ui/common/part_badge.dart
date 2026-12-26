import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

/// 分 P 數（`.part`）：高 17、圓角 5 的灰底小標「3P」。
class PartBadge extends StatelessWidget {
  const PartBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    return Container(
      height: 17,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.fill2,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        context.t.search.parts.count(count: count),
        style: TextStyle(
          fontSize: 11,
          height: 1,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
          color: colors.label2,
        ),
      ),
    );
  }
}
