import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/ui/common/paced_clock.dart';
import 'package:material_ui/material_ui.dart';

/// 正在播放的等化器（`.eq`）：三條 3 寬的條，[playing] 時各自跳動（高 4–12，
/// 一輪 900ms，錯開 300ms）；停住或系統要求減少動態時固定高 8。
class Equalizer extends StatefulWidget {
  const Equalizer({super.key, required this.playing, required this.label});

  final bool playing;

  /// 給螢幕閱讀器的名字。
  final String label;

  @override
  State<Equalizer> createState() => _EqualizerState();
}

class _EqualizerState extends State<Equalizer> {
  /// 一輪 900ms，一秒 12 格：跳動本來就短促，夠順。
  final _clock = PacedClock(hz: 12);

  void _sync() => _clock.running =
      widget.playing &&
      !FmpMotion.reduced(context) &&
      TickerMode.valuesOf(context).enabled;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(Equalizer old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          size: const Size(13, 12),
          painter: _BarsPainter(
            context.fmpColors.accent,
            _clock,
            animating: widget.playing && !FmpMotion.reduced(context),
          ),
        ),
      ),
    ),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.color, this.clock, {required this.animating})
    : super(repaint: clock);

  final Color color;
  final PacedClock clock;
  final bool animating;

  /// 0..1 的相位換成 4..12：0 與 1 在 4，0.5 在 12，ease-in-out。
  static double _height(double phase) {
    final p = phase - phase.floorToDouble();
    final t = p < .5 ? p * 2 : (1 - p) * 2;
    return 4 + 8 * Curves.easeInOut.transform(t);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (var i = 0; i < 3; i++) {
      final height = animating ? _height(clock.value / .9 - i / 3) : 8.0;
      canvas.drawRRect(
        RRect.fromLTRBR(
          i * 5.0,
          size.height - height,
          i * 5.0 + 3,
          size.height,
          const Radius.circular(1),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.color != color || old.animating != animating;
}
