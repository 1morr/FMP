import 'package:fmp/app/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

/// 換頁時在卡片與標頭之間移動的封面：兩頁用同一個 [tag]。直線移動，快慢照
/// [FmpMotion.morphCurve]。
class CoverHero extends StatelessWidget {
  const CoverHero({super.key, required this.tag, required this.child});

  final Object tag;
  final Widget child;

  @override
  Widget build(BuildContext context) => Hero(
    tag: tag,
    createRectTween: (begin, end) => _MorphRectTween(begin: begin, end: end),
    // 途中一直是大的那張縮放，不重新解碼、不閃。
    flightShuttleBuilder: (_, _, direction, from, to) => FittedBox(
      child:
          ((direction == HeroFlightDirection.push ? to : from).widget as Hero)
              .child,
    ),
    child: child,
  );
}

class _MorphRectTween extends RectTween {
  _MorphRectTween({super.begin, super.end});

  @override
  Rect? lerp(double t) => super.lerp(FmpMotion.morphCurve.transform(t));
}
