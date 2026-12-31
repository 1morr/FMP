import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:material_ui/material_ui.dart';

/// 分 P 數（`.part`）：灰底小標「3P」。
class PartBadge extends StatelessWidget {
  const PartBadge({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => _Badge(
    text: context.t.search.parts.count(count: count),
    ink: context.fmpColors.label2,
    fill: context.fmpColors.fill2,
  );
}

/// 存取等級（根目錄 `DESIGN.md` 第 2 節）：需會員是金底，需付費是外框。音源不給聽的
/// 只有字，沒有底，滑鼠停上去寫原因。
class AccessBadge extends StatelessWidget {
  const AccessBadge(this.access, {super.key, required this.source});

  final TrackAccess access;

  /// 音源的名稱，寫在原因裡。
  final String source;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final t = context.t.playlist.access;
    final reason = t.unavailableReason(source: source);
    return switch (access) {
      TrackAccess.membership => _Badge(
        text: t.membership,
        label: t.membershipLabel,
        ink: colors.memberInk,
        fill: colors.member,
      ),
      TrackAccess.purchase => _Badge(
        text: t.purchase,
        label: t.purchaseLabel,
        ink: colors.paid,
        border: colors.paid,
      ),
      TrackAccess.unavailable => Tooltip(
        message: reason,
        // 螢幕閱讀器讀的是下面的 label；觸控的長按留給整列的選單。
        excludeFromSemantics: true,
        triggerMode: TooltipTriggerMode.manual,
        child: _Badge(
          text: t.unavailable,
          label: '${t.unavailable}${context.t.playlist.countJoin}$reason',
          ink: colors.label2,
        ),
      ),
    };
  }
}

/// 高 17、圓角 5 的小標；沒有底也沒有框時只剩字。
class _Badge extends StatelessWidget {
  const _Badge({
    required this.text,
    required this.ink,
    this.label,
    this.fill,
    this.border,
  });

  final String text;

  /// 給螢幕閱讀器的；null 是讀 [text]。
  final String? label;
  final Color ink;
  final Color? fill;
  final Color? border;

  @override
  Widget build(BuildContext context) => Container(
    height: 17,
    padding: fill == null && border == null
        ? null
        : const EdgeInsets.symmetric(horizontal: 5),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: fill,
      border: switch (border) {
        final color? => Border.all(color: color, width: 1.25),
        null => null,
      },
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      text,
      semanticsLabel: label,
      maxLines: 1,
      style: TextStyle(
        fontSize: 11,
        height: 1,
        fontWeight: FontWeight.w600,
        letterSpacing: 0,
        color: ink,
      ),
    ),
  );
}
