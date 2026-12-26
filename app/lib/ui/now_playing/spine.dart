import 'package:flutter/foundation.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

/// 書脊式進度（`docs/design/DESIGN.md`〈手機〉）：膠囊本身就是進度條。
/// 已播放的部分 [progress]（0–1）疊一層 13% 的玻璃字色，交界是一條 1.5 寬的
/// 折線，只露出上下各 7，不切過文字。放在玻璃裡、內容底下；[progress] 變了
/// 只重畫這一層。
///
/// 桌面的播放膠囊可以改進度：[drag] 是拖動中的位置（蓋過 [progress]），滑鼠
/// 移到空白處時 [hovered] 讓折線加粗到 3，[hint] 是滑鼠的位置，在那裡畫一條
/// 淡刻線。
class Spine extends StatelessWidget {
  const Spine({
    super.key,
    required this.progress,
    this.drag,
    this.hint,
    this.hovered = false,
  });

  final ValueListenable<double> progress;
  final double? drag;
  final double? hint;
  final bool hovered;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.infinite,
      painter: SpinePainter(
        progress: progress,
        drag: drag,
        hint: hint,
        crease: hovered ? 3 : 1.5,
        ink: context.fmpColors.glassInk,
      ),
    ),
  );
}

@visibleForTesting
class SpinePainter extends CustomPainter {
  SpinePainter({
    required this.progress,
    required this.drag,
    required this.hint,
    required this.crease,
    required this.ink,
  }) : super(repaint: progress);

  final ValueListenable<double> progress;
  final double? drag;
  final double? hint;

  /// 折線的寬。
  final double crease;
  final Color ink;

  /// 播到哪裡（0–1）。
  double get at => drag ?? progress.value;

  @override
  void paint(Canvas canvas, Size size) {
    void mark(double x, double width, double alpha) {
      final paint = Paint()..color = ink.withValues(alpha: alpha);
      canvas
        ..drawRect(Rect.fromLTWH(x - width / 2, 0, width, 7), paint)
        ..drawRect(
          Rect.fromLTWH(x - width / 2, size.height - 7, width, 7),
          paint,
        );
    }

    final played = at * size.width;
    if (played > 0) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, played, size.height),
        Paint()..color = ink.withValues(alpha: .13),
      );
      mark(played, crease, .7);
    }
    if (hint case final hint?) mark(hint * size.width, 1.5, .45);
  }

  @override
  bool shouldRepaint(SpinePainter old) =>
      old.drag != drag ||
      old.hint != hint ||
      old.crease != crease ||
      old.ink != ink ||
      old.progress != progress;
}
