import 'dart:async';
import 'dart:math' as math;

import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:material_ui/material_ui.dart';

/// 載入中的一圈（根目錄 `DESIGN.md` 第 10 節）：要播、還沒出聲時轉。前
/// [delay] 不出現，本來就快的不閃一下。
class LoadingRing extends StatefulWidget {
  const LoadingRing({
    super.key,
    required this.size,
    required this.color,
    this.stroke = 2,
  });

  static const delay = Duration(milliseconds: 150);

  final double size;
  final Color color;
  final double stroke;

  @override
  State<LoadingRing> createState() => _LoadingRingState();
}

class _LoadingRingState extends State<LoadingRing>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: Spinner.period,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final Timer _delay;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _delay = Timer(LoadingRing.delay, () {
      setState(() => _shown = true);
      _turn.repeat();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 減少動態效果時轉慢（同 `FmpButton` 的轉圈）。
    _turn.duration = FmpMotion.reduced(context)
        ? Spinner.reducedPeriod
        : Spinner.period;
    if (_turn.isAnimating) _turn.repeat();
  }

  @override
  void dispose() {
    _delay.cancel();
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.t.nowPlaying.loading,
    child: SizedBox.square(
      dimension: widget.size,
      child: PreservedFade(
        opacity: _shown ? 1 : 0,
        duration: FmpMotion.fast,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _RingPainter(_turn, widget.color, widget.stroke),
          ),
        ),
      ),
    ),
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.turn, this.color, this.stroke) : super(repaint: turn);

  final Animation<double> turn;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawArc(
        rect,
        0,
        math.pi * 2,
        false,
        paint..color = color.withValues(alpha: .2),
      )
      ..drawArc(
        rect,
        turn.value * math.pi * 2 - math.pi / 2,
        math.pi * .55,
        false,
        paint..color = color,
      );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color || old.stroke != stroke;
}
