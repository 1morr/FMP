import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:material_ui/material_ui.dart';

/// 空的頁面（根目錄 `DESIGN.md` 第 12 節、決定 0150）：一句話，下面選用的一顆
/// 按鈕；[picture] 是那句話上面的圖，只有音樂庫用。整組水平置中，沒有說明文字。
///
/// 是一個 sliver，放在頁面捲動區的頁首後面，離頁首 [gap]。
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.gap,
    required this.title,
    this.picture,
    this.action,
  });

  final double gap;
  final String title;
  final Widget? picture;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final touch = FormFactor.of(context).density == Density.touch;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(FmpSpace.s5, gap, FmpSpace.s5, 0),
      sliver: SliverToBoxAdapter(
        child: Column(
          children: [
            if (picture case final picture?) ...[
              picture,
              const SizedBox(height: FmpSpace.s8),
            ],
            Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: touch ? 20 : 17,
                height: touch ? 25 / 20 : 22 / 17,
                fontWeight: FontWeight.w700,
                letterSpacing: 0,
                color: context.fmpColors.label,
              ),
            ),
            if (action case final action?) ...[
              const SizedBox(height: FmpSpace.s4),
              action,
            ],
          ],
        ),
      ),
    );
  }
}
