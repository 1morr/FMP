import 'package:fmp/app/glass/glass.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as lg;
import 'package:material_ui/material_ui.dart';

/// 浮在 [Glass] 上面、跟著手指走的透明玻璃膠囊：放大、沿著方向拉長與折射
/// 由 `liquid_glass_easy` 的 `LiquidGlassMotionPill` 做，位置（[center]）與何時
/// 拿起（[lifted]）由外面給。
///
/// 它把畫在它前面的東西（玻璃、字、圖示）一起折射，所以放在它們上面、[Glass]
/// 的外面（裡面會被裁掉）。每一格都算一次折射：只在拿起到落定之間放進畫面，
/// 而且只在折射級（`drawnGlassTierProvider`）用。
class GlassPill extends StatelessWidget {
  const GlassPill({
    super.key,
    required this.center,
    required this.lifted,
    required this.presence,
    required this.restSize,
    required this.liftedSize,
    required this.maxStretch,
    required this.stretchGain,
  });

  /// 膠囊中心，這個元件的座標。
  final Offset center;
  final bool lifted;

  /// 玻璃有多明顯：0 完全看不見，1 是全部的折射與邊光。
  final double presence;

  final Size restSize;
  final Size liftedSize;

  /// 最多拉長（同時壓扁）的比例，與加速度換成拉長的倍率。
  final double maxStretch;
  final double stretchGain;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return lg.LiquidGlassMotionPill(
      center: center,
      active: lifted,
      restSize: restSize,
      activeSize: liftedSize,
      honorBackdropAlpha: false,
      motion: lg.LiquidGlassLensMotionSpec(
        maxDeformation: maxStretch,
        sensitivity: stretchGain,
      ),
      style: lg.LiquidGlassStyle(
        // 光的方向同 [Glass] 的邊光：左上最亮，右下七成。
        specular: lg.LiquidGlassLight.specular(
          thickness: 1.6,
          angle: 62,
          intensity: (dark ? .7 : 1) * presence,
          oppositeIntensity: .7,
        ),
        color: Color.fromRGBO(255, 255, 255, (dark ? .06 : .14) * presence),
        blur: 0,
        refractionIndex: 1 + .05 * presence,
        refractionWidth: 18,
        dispersion: 1 * presence,
        shadow: lg.LiquidGlassShadow(blur: 9, opacity: .26 * presence),
      ),
    );
  }
}
