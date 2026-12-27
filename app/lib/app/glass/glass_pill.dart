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
    required this.bend,
    required this.bendWidth,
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

  /// 最外緣把底下的東西移多遠，與往裡多寬才淡完（邏輯像素）。寬度比膠囊還
  /// 大是故意的：窄了取樣會倒折，壓在邊上的字會碎。
  final double bend;
  final double bendWidth;

  /// 最多拉長（同時壓扁）的比例，與加速度換成拉長的倍率。
  final double maxStretch;
  final double stretchGain;

  @override
  Widget build(BuildContext context) {
    // [GlassStage] 裡的玻璃共用同一次讀到的畫面，那一次還沒有導覽與字；膠囊要
    // 自己讀，否則拿起時底下的字會消失（iPhone 模擬器看不出來，macOS 會）。
    return lg.LiquidGlassBatch.exclude(
      child: lg.LiquidGlassMotionPill(
        center: center,
        active: lifted,
        restSize: restSize,
        activeSize: liftedSize,
        // 縮回去和外面淡出的時間差不多，不留兩圈大小不同的框。
        contractStiffness: 330,
        contractDamping: 31,
        honorBackdropAlpha: false,
        motion: lg.LiquidGlassLensMotionSpec(
          maxDeformation: maxStretch,
          sensitivity: stretchGain,
        ),
        style: lg.LiquidGlassStyle(
          // 兩端亮、上下緣中間淡，和 [Glass] 自己畫的邊光搭得起來。
          specular: lg.LiquidGlassLight.specular(
            thickness: 2.5,
            sharpness: .9,
            spread: .5,
            angle: 62,
            intensity: presence,
            // 不給顏色時它提亮底下的，邊上的白字會更刺眼。
            color: const Color.fromRGBO(255, 255, 255, .5),
          ),
          color: Color.fromRGBO(255, 255, 255, .08 * presence),
          // 有一點點模糊，正中間的字就糊了。
          blur: 0,
          refractionIndex: glassRefractionIndex(bend * presence),
          refractionWidth: bendWidth,
          // 再多，白字的邊會出現彩虹紋。
          dispersion: .3 * presence,
          shadow: lg.LiquidGlassShadow(blur: 9, opacity: .26 * presence),
        ),
      ),
    );
  }
}
