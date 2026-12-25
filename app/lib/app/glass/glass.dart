import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass_effect.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as lg;
import 'package:material_ui/material_ui.dart';

export 'package:fmp/app/glass/glass_effect.dart';

/// 「輕量」（standard 級）regular 與 clear 玻璃的模糊值，高斯 sigma（邏輯像素）。
/// 擁有者看過 Windows 的量測後定；成本和模糊值無關（事實 K21）。
const double standardBlur = 18;

/// 玻璃的變體（根目錄 `DESIGN.md` 第 6 節）。
enum GlassVariant {
  /// 播放列、dock、頂列按鈕、小膠囊：填色跟著底下的亮度變。
  regular(
    _VariantSpec(
      bezel: (.42, 24),
      bend: (.52, 32),
      blur: 2.8,
      saturation: 2.3,
      dispersion: 1,
      liteBlur: standardBlur,
      adaptive: true,
    ),
  ),

  /// 側欄：面積大、上面整片是字，所以模糊得多，填色固定。
  side(
    _VariantSpec(
      bezel: (.2, 26),
      bend: (.3, 40),
      blur: 18,
      saturation: 2.2,
      dispersion: 2,
      liteBlur: standardBlur,
      glow: _GlowSpec(depth: 26, intensity: .24),
    ),
  ),

  /// 播放頁與封面上的按鈕；字固定白，底下要有暗層才讀得清。
  clear(
    _VariantSpec(
      bezel: (.42, 18),
      bend: (.5, 22),
      blur: 2.4,
      saturation: 1.7,
      dispersion: 1.5,
      liteBlur: standardBlur,
      ink: Color(0xFFFFFFFF),
      minimalFill: Color.fromRGBO(22, 23, 24, .72),
    ),
  ),

  /// 承載文字的浮層：選單、sheet、對話框、警示框、提示。不折射，每一級
  /// 都一樣厚（minimal 時一樣是實心）。
  thick(_VariantSpec(refracts: false, liteBlur: 28));

  const GlassVariant(this._spec);

  final _VariantSpec _spec;
}

/// 邊緣內側那圈柔光的深度（邏輯像素）與強度（0–1）。
class _GlowSpec {
  const _GlowSpec({required this.depth, required this.intensity});

  final double depth;
  final double intensity;
}

/// 一個變體在各級的參數（根目錄 `DESIGN.md` 6.1）；填色在 [_Palette]，因為它
/// 跟深淺色走。
class _VariantSpec {
  const _VariantSpec({
    this.refracts = true,
    this.bezel = (0, 0),
    this.bend = (0, 0),
    this.blur = 0,
    this.saturation = 1,
    this.dispersion = 0,
    required this.liteBlur,
    this.adaptive = false,
    this.glow = const _GlowSpec(depth: 12, intensity: .13),
    this.ink,
    this.minimalFill,
  });

  /// false 時折射級也畫 lite glass。
  final bool refracts;

  /// 會彎的邊緣有多寬、最外緣把底下的東西移多遠：都是（短邊的比例, 上限），
  /// 邏輯像素。
  final (double, double) bezel;
  final (double, double) bend;

  final double blur;
  final double saturation;
  final double dispersion;

  /// lite glass 的模糊；lite glass 沒有飽和度參數（事實 K21）。
  final double liteBlur;

  /// 填色與字色看底下的亮度（[GlassStage]）。
  final bool adaptive;

  final _GlowSpec glow;

  /// 固定的字色；null 用主題的玻璃字色。
  final Color? ink;

  /// minimal 的填色；null 用主題的玻璃實心色。
  final Color? minimalFill;

  static double _of((double, double) spec, double shortSide) =>
      math.min(spec.$1 * shortSide, spec.$2);

  double bezelOf(double shortSide) => _of(bezel, shortSide);
  double bendOf(double shortSide) => _of(bend, shortSide);
}

/// 最外緣的位移（邏輯像素）換成套件的 `refractionIndex`。套件的 shader 在
/// 最外緣把底下移 `70 × √(1 − 1/n²)`（`liquid_glass_common.glsl` 的
/// `computeRefractedPosition`，深度固定 70），這裡反過來解。
double _refractionIndex(double displacement) {
  final bent = (displacement / 70).clamp(0.0, .95);
  return 1 / math.sqrt(1 - bent * bent);
}

/// 玻璃底下的內容（[background]）與浮在上面的玻璃（[child]）。
/// [GlassVariant.regular] 每秒讀幾次 [background] 縮得很小的樣子，照自己底下
/// 那一塊的平均亮度決定填色與字色；不在這裡面的玻璃只跟主題走。
class GlassStage extends StatelessWidget {
  const GlassStage({super.key, required this.background, required this.child});

  final Widget background;
  final Widget child;

  @override
  Widget build(BuildContext context) => lg.LiquidGlassView(
    // 只讀亮度，不必一直擷取整張背景：能折射時套件直接讀畫面；不能時玻璃不用
    // `LiquidGlassLens`（[drawnGlassTierProvider]），否則它會拿這張不更新的
    // 擷取當底。
    realTimeCapture: false,
    adaptiveSampling: const lg.LiquidGlassAdaptiveSampling(),
    // 頁面自己是透明的；沒有底色時空白處會被讀成黑的。
    backgroundWidget: ColoredBox(
      color: context.fmpColors.bg,
      child: background,
    ),
    child: child,
  );
}

/// 浮在內容上的玻璃（根目錄 `DESIGN.md` 第 6 節）。三級都藏在這個元件後面：
/// 折射級是 `liquid_glass_easy` 的 `LiquidGlassLens`，standard 是它的 lite
/// glass，minimal 是自己畫的實心填色（brief〈介面〉）。折射、模糊與
/// 填色由套件畫，邊光與陰影三級共用，由這裡畫。
///
/// 級數跟著 App 的「玻璃效果」（[drawnGlassTierProvider]），[tier] 可以讓這個
/// 實例再往下降。換級時版面不變，只有材質變。大小由 [child] 決定。
///
/// [child] 裡的 `context.fmpColors` 是這塊玻璃上該用的顏色：淺色主題的玻璃
/// 底下是暗的時，填色變深，裡面的字與圖示跟著換成深色主題那一套。
class Glass extends ConsumerStatefulWidget {
  const Glass({
    super.key,
    this.variant = GlassVariant.regular,
    this.radius,
    this.tier,
    required this.child,
  });

  final GlassVariant variant;

  /// 圓角；null 是膠囊。大於短邊一半時取短邊一半。
  final double? radius;

  /// 這個實例最高到哪一級，例如捲動時降到 standard；null 跟著「玻璃效果」。
  /// 比「玻璃效果」高時取「玻璃效果」。
  final GlassTier? tier;

  final Widget child;

  @override
  ConsumerState<Glass> createState() => _GlassState();
}

class _GlassState extends ConsumerState<Glass> {
  /// 翻面與不翻面、換級時外面包的東西不同，內容留著原來的狀態。
  final _content = GlobalKey(debugLabel: 'glass content');

  static const _flip = Duration(milliseconds: 280);

  @override
  Widget build(BuildContext context) {
    final tier = ref.watch(drawnGlassTierProvider).atMost(widget.tier);
    final brightness = Theme.of(context).brightness;
    final palette = _Palette.of(brightness);
    if (!widget.variant._spec.adaptive || tier == GlassTier.minimal) {
      return _surface(context, tier, palette, onDark: null);
    }
    final dark = brightness == Brightness.dark;
    // 深色主題永遠是深玻璃，填色隨底下的亮度連續變濃；淺色主題在兩套之間翻面。
    return lg.LiquidGlassAdaptiveArea(
      adaptivity: lg.LiquidGlassAdaptivity(
        glassColorOnDark: palette.fill,
        glassColorOnLight: palette.fillOnLight,
        contentColorOnDark: const Color(0xFFFFFFFF),
        contentColorOnLight: dark
            ? const Color(0xFFFFFFFF)
            : const Color(0xFF000000),
        continuousGlassColor: dark,
        darkBelow: .5,
        lightAbove: .6,
        duration: _flip,
      ),
      child: lg.LiquidGlassAdaptiveContent(
        // 內容色在黑白之間走，紅色那一格就是翻面走到哪裡（1 是底下暗）。
        builder: (context, color, _) =>
            _surface(context, tier, palette, onDark: dark ? null : color.r),
      ),
    );
  }

  /// [onDark] 是淺色主題翻面的進度（1 是底下暗、玻璃變深）；不翻面的是 null。
  Widget _surface(
    BuildContext context,
    GlassTier tier,
    _Palette palette, {
    required double? onDark,
  }) {
    final spec = widget.variant._spec;
    final theme = Theme.of(context);
    final base = context.fmpColors;
    final colors = onDark == null || onDark == 0
        ? base
        : base.lerp(FmpColors.of(Brightness.dark, base.accentChoice), onDark);
    final ink = spec.ink ?? colors.glassInk;
    final cornerRadius = widget.radius ?? double.infinity;

    Widget content = KeyedSubtree(
      key: _content,
      child: IconTheme.merge(
        data: IconThemeData(color: ink),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: ink),
          child: widget.child,
        ),
      ),
    );
    if (onDark != null) {
      content = Theme(
        data: theme.copyWith(extensions: [...theme.extensions.values, colors]),
        child: content,
      );
    }
    final emptyLight =
        widget.variant == GlassVariant.side &&
        theme.brightness == Brightness.dark &&
        tier != GlassTier.minimal;

    return CustomPaint(
      painter: _ShadowPainter(cornerRadius, palette.shadow),
      child: ClipRRect(
        clipper: _RRectClipper(cornerRadius),
        child: Stack(
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, box) => _backdrop(
                  tier,
                  spec.minimalFill ?? colors.glassSolid,
                  palette,
                  onDark,
                  _clampRadius(cornerRadius, box.biggest),
                  box.biggest.shortestSide,
                ),
              ),
            ),
            if (emptyLight) const Positioned.fill(child: _EmptySideLight()),
            content,
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _RimPainter(
                    radius: cornerRadius,
                    light: palette.rimLight,
                    white: palette.rimWhite,
                    // 實心底上只留淡淡一道。
                    strength: tier == GlassTier.minimal ? .4 : 1,
                    glow: spec.glow,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _backdrop(
    GlassTier tier,
    Color minimalFill,
    _Palette palette,
    double? onDark,
    double cornerRadius,
    double shortSide,
  ) {
    if (tier == GlassTier.minimal) return ColoredBox(color: minimalFill);
    final spec = widget.variant._spec;
    final fill = palette.fillOf(widget.variant);
    final shape = lg.LiquidGlassShape.roundedRectangle(
      cornerRadius: cornerRadius,
    );
    if (tier == GlassTier.standard || !spec.refracts) {
      return lg.LiquidGlassLite(
        shape: shape,
        // 邊光由 [_RimPainter] 畫，關掉套件自己的。
        borderAlpha: 0,
        blur: spec.liteBlur,
        color: spec.adaptive
            ? Color.lerp(palette.liteOnLight, palette.liteOnDark, onDark ?? 1)!
            : fill,
      );
    }
    return lg.LiquidGlassLens(
      style: lg.LiquidGlassStyle(
        shape: shape,
        // 邊光由 [_RimPainter] 畫，關掉套件自己的。
        specular: const lg.LiquidGlassLight.specular(
          thickness: 0,
          intensity: 0,
        ),
        refractionIndex: _refractionIndex(spec.bendOf(shortSide)),
        refractionWidth: spec.bezelOf(shortSide),
        dispersion: spec.dispersion,
        blur: spec.blur,
        saturation: spec.saturation,
        // regular 的填色由外面的 LiquidGlassAdaptiveArea 給。
        color: fill,
      ),
    );
  }
}

/// 字後面的墊色（根目錄 `DESIGN.md` 6.3）：深色主題的玻璃填色薄，墊一塊柔邊
/// 的深色保住字，外圈不墊才看得到折射。只有折射級需要；其他級和淺色主題
/// 不畫。底下本來就暗的地方看不出來，所以濃度固定。
class GlassPad extends ConsumerWidget {
  const GlassPad({
    super.key,
    this.opacity = .4,
    this.inset = EdgeInsets.zero,
    this.circle = false,
    required this.child,
  });

  final double opacity;

  /// 從 [child] 的框往裡縮多少；柔邊再往外散 7。
  final EdgeInsets inset;
  final bool circle;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown =
        Theme.of(context).brightness == Brightness.dark &&
        ref.watch(drawnGlassTierProvider) == GlassTier.refract;
    final color = Color.fromRGBO(12, 13, 14, opacity);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (shown)
          Positioned.fill(
            child: IgnorePointer(
              child: Padding(
                padding: inset,
                // Flutter 的陰影在框裡面也畫，中間就是整塊的底，不另外填色。
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: circle ? BoxShape.circle : BoxShape.rectangle,
                    borderRadius: circle ? null : BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(color: color, blurRadius: 9, spreadRadius: 7),
                    ],
                  ),
                ),
              ),
            ),
          ),
        child,
      ],
    );
  }
}

/// 側欄底下空著時的三層明暗（根目錄 `DESIGN.md` 6.5）：左上與右下各一處淡淡
/// 的光、右側微暗，看起來才是玻璃而不是一塊灰板。
class _EmptySideLight extends StatelessWidget {
  const _EmptySideLight();

  @override
  Widget build(BuildContext context) =>
      const IgnorePointer(child: CustomPaint(painter: _EmptySidePainter()));
}

class _EmptySidePainter extends CustomPainter {
  const _EmptySidePainter();

  @override
  void paint(Canvas canvas, Size size) {
    const white = Color(0xFFFFFFFF);
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment(-1, -.05),
          end: Alignment(1, .05),
          colors: [Color(0x00000000), Color.fromRGBO(0, 0, 0, .16)],
          stops: [.55, 1],
        ).createShader(rect),
    );
    void pool(Offset at, Size reach, List<(double, double)> stops) {
      canvas
        ..save()
        ..clipRect(rect)
        ..translate(at.dx, at.dy)
        ..scale(reach.width, reach.height)
        ..drawCircle(
          Offset.zero,
          1,
          Paint()
            ..shader = ui.Gradient.radial(
              Offset.zero,
              1,
              [for (final (_, a) in stops) white.withValues(alpha: a)],
              [for (final (at, _) in stops) at],
            ),
        )
        ..restore();
    }

    pool(
      Offset(size.width, size.height),
      Size(size.width * .9, size.height * .3),
      const [(0, .05), (1, 0)],
    );
    pool(Offset.zero, Size(size.width * 1.15, size.height * .4), const [
      (0, .088),
      (.55, .03),
      (1, 0),
    ]);
  }

  @override
  bool shouldRepaint(_EmptySidePainter old) => false;
}

/// 玻璃自己的色值（根目錄 `DESIGN.md` 6.2、6.4、6.6）；實心底與字色在主題的
/// [FmpColors]。
class _Palette {
  const _Palette({
    required this.fill,
    required this.fillOnLight,
    required this.liteOnDark,
    required this.liteOnLight,
    required this.sideFill,
    required this.clearFill,
    required this.thickFill,
    required this.rimLight,
    required this.rimWhite,
    required this.shadow,
  });

  static _Palette of(Brightness brightness) => switch (brightness) {
    Brightness.dark => _dark,
    Brightness.light => _light,
  };

  static const _dark = _Palette(
    fill: Color.fromRGBO(48, 50, 52, .38),
    fillOnLight: Color.fromRGBO(15, 16, 17, .56),
    liteOnDark: Color.fromRGBO(22, 23, 24, .72),
    liteOnLight: Color.fromRGBO(22, 23, 24, .72),
    sideFill: Color.fromRGBO(25, 26, 27, .62),
    clearFill: Color.fromRGBO(255, 255, 255, .11),
    thickFill: Color.fromRGBO(34, 36, 37, .68),
    rimLight: 1.8,
    rimWhite: .34,
    shadow: [
      BoxShadow(
        color: Color.fromRGBO(0, 0, 0, .5),
        offset: Offset(0, 10),
        blurRadius: 28,
        spreadRadius: -6,
      ),
      BoxShadow(
        color: Color.fromRGBO(0, 0, 0, .34),
        offset: Offset(0, 1),
        blurRadius: 2,
      ),
    ],
  );

  static const _light = _Palette(
    fill: Color.fromRGBO(29, 30, 31, .66),
    fillOnLight: Color.fromRGBO(255, 255, 255, .72),
    liteOnDark: Color.fromRGBO(29, 30, 31, .66),
    liteOnLight: Color.fromRGBO(255, 255, 255, .72),
    sideFill: Color.fromRGBO(252, 253, 253, .66),
    clearFill: Color.fromRGBO(255, 255, 255, .11),
    thickFill: Color.fromRGBO(252, 253, 253, .74),
    rimLight: 1.25,
    rimWhite: .82,
    shadow: [
      BoxShadow(
        color: Color.fromRGBO(10, 20, 20, .2),
        offset: Offset(0, 10),
        blurRadius: 26,
        spreadRadius: -6,
      ),
      BoxShadow(
        color: Color.fromRGBO(10, 20, 20, .13),
        offset: Offset(0, 1),
        blurRadius: 2,
      ),
    ],
  );

  /// regular 的填色：底下是暗的、底下是亮的。
  final Color fill;
  final Color fillOnLight;

  /// 「輕量」時的 regular。
  final Color liteOnDark;
  final Color liteOnLight;

  final Color sideFill;
  final Color clearFill;
  final Color thickFill;

  /// 邊光把底下提亮幾倍、再加多少白（黑底上提不亮，靠這點白）。
  final double rimLight;
  final double rimWhite;
  final List<BoxShadow> shadow;

  Color fillOf(GlassVariant variant) => switch (variant) {
    GlassVariant.regular => fill,
    GlassVariant.side => sideFill,
    GlassVariant.clear => clearFill,
    GlassVariant.thick => thickFill,
  };
}

double _clampRadius(double radius, Size size) =>
    math.min(radius, size.shortestSide / 2);

RRect _rrect(Size size, double radius) => RRect.fromRectAndRadius(
  Offset.zero & size,
  Radius.circular(_clampRadius(radius, size)),
);

class _RRectClipper extends CustomClipper<RRect> {
  const _RRectClipper(this.radius);

  final double radius;

  @override
  RRect getClip(Size size) => _rrect(size, radius);

  @override
  bool shouldReclip(_RRectClipper oldClipper) => oldClipper.radius != radius;
}

/// `--shadow-float`。像 CSS 的 box-shadow 一樣只畫在外面：半透明的玻璃底下
/// 不能透出自己的陰影，backdrop 也不能讀到它。
class _ShadowPainter extends CustomPainter {
  const _ShadowPainter(this.radius, this.shadows);

  final double radius;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = _rrect(size, radius);
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect((Offset.zero & size).inflate(100))
          ..addRRect(rrect),
      );
    for (final shadow in shadows) {
      canvas.drawRRect(
        rrect.shift(shadow.offset).inflate(shadow.spreadRadius),
        shadow.toPaint(),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShadowPainter old) =>
      old.radius != radius || old.shadows != shadows;
}

/// 邊光（根目錄 `DESIGN.md` 6.4）：光從左上來，左上那道最亮，右下是它的七成；
/// 上緣往右、下緣往左漸漸沒了，不是一整圈。顏色取玻璃邊緣已經畫好的，提亮
/// [light] 倍再加一點白。往內還有一圈很淡的柔光（[glow]）。
///
/// 不用套件的 `specular`：它的亮度只看邊緣的朝向，長膠囊的上緣每一點朝向都
/// 一樣，畫出來是一整條等亮的線（5.2.0 的 `liquid_glass_border.glsl`）。這裡
/// 沿外框取點，每點一個亮度，用一次頂點網格畫，不必讀 backdrop。
class _RimPainter extends CustomPainter {
  const _RimPainter({
    required this.radius,
    required this.light,
    required this.white,
    required this.strength,
    required this.glow,
  });

  final double radius;
  final double light;
  final double white;
  final double strength;
  final _GlowSpec glow;

  /// 光的方向，由玻璃中心指向光。
  static const _angle = -118 * math.pi / 180;

  static double _ease(double t) => t * t * (3 - 2 * t);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final r = _clampRadius(radius, size);
    final (w, h) = (size.width, size.height);

    // 外框上的點與朝外的法線，順時針，頭尾相接。
    final outline = <(Offset, Offset)>[];
    void edge(Offset from, Offset to, Offset normal) {
      final steps = ((to - from).distance / 24).ceil().clamp(1, 48);
      for (var i = 0; i <= steps; i++) {
        outline.add((Offset.lerp(from, to, i / steps)!, normal));
      }
    }

    void corner(Offset center, double start) {
      const steps = 14;
      for (var i = 0; i <= steps; i++) {
        final normal = Offset.fromDirection(start + math.pi / 2 * i / steps);
        outline.add((center + normal * r, normal));
      }
    }

    edge(Offset(r, 0), Offset(w - r, 0), const Offset(0, -1));
    corner(Offset(w - r, r), -math.pi / 2);
    edge(Offset(w, r), Offset(w, h - r), const Offset(1, 0));
    corner(Offset(w - r, h - r), 0);
    edge(Offset(w - r, h), Offset(r, h), const Offset(0, 1));
    corner(Offset(r, h - r), math.pi / 2);
    edge(Offset(0, h - r), Offset(0, r), const Offset(-1, 0));
    corner(Offset(r, r), math.pi);
    outline.add(outline.first);

    // 由外往內的幾圈與各圈的亮度：外緣 1.6 內是亮線，再往內是柔光。
    final depth = math.min(glow.depth, size.shortestSide / 2);
    final rings = <(double, double)>[
      for (final inside in [0.0, .35, 1.0, 1.65, depth * .3, depth * .6, depth])
        (
          inside,
          math.min(
            1,
            (1 - (inside - .35) / 1.3).clamp(0.0, 1.0) +
                glow.intensity * math.pow(1 - inside / depth, 2),
          ),
        ),
    ];

    final toLight = Offset.fromDirection(_angle);
    final positions = <Offset>[];
    final alphas = <double>[];
    for (final (point, normal) in outline) {
      final facing = normal.dx * toLight.dx + normal.dy * toLight.dy;
      final along = _ease((point.dx / w).clamp(0.0, 1.0));
      final run = facing > 0 ? 1 - .9 * along : .7 * (.06 + .94 * along);
      final lit = strength * run * math.pow(facing.abs(), 1.9);
      for (final (inside, value) in rings) {
        positions.add(point - normal * inside);
        alphas.add(lit * value);
      }
    }
    final indices = <int>[];
    final n = rings.length;
    for (var i = 0; i + 1 < outline.length; i++) {
      for (var j = 0; j + 1 < n; j++) {
        final a = i * n + j;
        indices.addAll([a, a + 1, a + n, a + 1, a + n + 1, a + n]);
      }
    }

    void draw(Color color, BlendMode mode) => canvas.drawVertices(
      ui.Vertices(
        ui.VertexMode.triangles,
        positions,
        colors: [for (final a in alphas) color.withValues(alpha: color.a * a)],
        indices: indices,
      ),
      BlendMode.dst,
      Paint()..blendMode = mode,
    );

    // 加亮（底色 ÷ (1 − c)）就是乘上 1 ÷ (1 − c) 倍。
    final c = 1 - 1 / light;
    draw(Color.from(alpha: 1, red: c, green: c, blue: c), BlendMode.colorDodge);
    draw(
      Color.from(alpha: white, red: 1, green: 1, blue: 1),
      BlendMode.srcOver,
    );
  }

  @override
  bool shouldRepaint(_RimPainter old) =>
      old.radius != radius ||
      old.light != light ||
      old.white != white ||
      old.strength != strength ||
      old.glow != glow;
}
