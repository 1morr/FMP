import 'dart:ui' as ui;

import 'package:fmp/app/glass/glass_effect.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

/// 玻璃示意圖底下的封面：要有顏色才看得出折射與模糊；避開紫色（根目錄
/// `DESIGN.md` 第 1 節）。
const _covers = [
  Color(0xFFC98A6B),
  Color(0xFF6A998E),
  Color(0xFFCFB06F),
  Color(0xFF6F92A6),
  Color(0xFFAD6A60),
];

void _block(Canvas canvas, Rect rect, double radius, Color color) =>
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius)),
      Paint()..color = color,
    );

/// 主題的示意圖：用那個主題的中性色畫一個縮小的 App；跟隨系統是同一個畫面左半
/// 淺、右半深。手機畫直的（標題、封面、底部兩塊玻璃），其他畫有側欄的視窗。
class ThemePreview extends CustomPainter {
  const ThemePreview(this.mode, {required this.phone});

  final ThemeMode mode;
  final bool phone;

  static const _window = Size(160, 100);
  static const _phone = Size(108, 136);

  static double aspectRatio({required bool phone}) =>
      (phone ? _phone : _window).aspectRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final logical = phone ? _phone : _window;
    canvas.scale(size.width / logical.width, size.height / logical.height);
    void app(Brightness brightness) {
      final colors = FmpColors.of(brightness);
      canvas.drawRect(Offset.zero & logical, Paint()..color = colors.bg);
      phone ? _paintPhone(canvas, colors) : _paintWindow(canvas, colors);
    }

    switch (mode) {
      case ThemeMode.light:
        app(Brightness.light);
      case ThemeMode.dark:
        app(Brightness.dark);
      case ThemeMode.system:
        app(Brightness.light);
        canvas
          ..save()
          ..clipRect(
            Rect.fromLTRB(logical.width / 2, 0, logical.width, logical.height),
          );
        app(Brightness.dark);
        canvas.restore();
    }
  }

  void _paintWindow(Canvas canvas, FmpColors colors) {
    _block(canvas, const Rect.fromLTWH(5, 5, 32, 90), 6, colors.fill);
    for (var i = 0; i < 4; i++) {
      _block(
        canvas,
        Rect.fromLTWH(10, 15 + i * 9, i.isEven ? 20 : 15, 3),
        1.5,
        i == 0 ? colors.label2 : colors.label4,
      );
    }
    _block(canvas, const Rect.fromLTWH(46, 12, 28, 5), 2.5, colors.label);
    for (var i = 0; i < 4; i++) {
      _block(canvas, Rect.fromLTWH(46 + i * 28, 25, 23, 23), 3, colors.fill2);
    }
    for (var i = 0; i < 2; i++) {
      final y = 56.0 + i * 12;
      _block(canvas, Rect.fromLTWH(46, y, 8, 8), 2, colors.fill2);
      _block(
        canvas,
        Rect.fromLTWH(58, y + 2.5, i == 0 ? 52 : 40, 3),
        1.5,
        colors.label4,
      );
    }
    _bar(canvas, const Rect.fromLTWH(46, 82, 107, 12), colors);
  }

  void _paintPhone(Canvas canvas, FmpColors colors) {
    _block(canvas, const Rect.fromLTWH(10, 14, 40, 7), 3.5, colors.label);
    for (var i = 0; i < 3; i++) {
      _block(canvas, Rect.fromLTWH(10 + i * 39, 30, 34, 34), 4, colors.fill2);
    }
    for (var i = 0; i < 2; i++) {
      final y = 73.0 + i * 15;
      _block(canvas, Rect.fromLTWH(10, y, 10, 10), 2, colors.fill2);
      _block(
        canvas,
        Rect.fromLTWH(26, y + 3, i == 0 ? 62 : 48, 4),
        2,
        colors.label4,
      );
    }
    _bar(canvas, const Rect.fromLTWH(8, 114, 72, 14), colors);
    _bar(canvas, const Rect.fromLTWH(86, 114, 14, 14), colors);
  }

  static void _bar(Canvas canvas, Rect rect, FmpColors colors) {
    _block(canvas, rect, rect.height / 2, colors.glassSolid);
    _block(canvas, rect, rect.height / 2, colors.fill2);
  }

  @override
  bool shouldRepaint(ThemePreview old) =>
      old.mode != mode || old.phone != phone;
}

/// 玻璃效果的示意圖：一排封面上疊一條膠囊。完整把底下折彎、留邊光，輕量只有
/// 模糊，關閉是實心。
class GlassPreview extends CustomPainter {
  const GlassPreview(this.tier, this.colors);

  final GlassTier tier;
  final FmpColors colors;

  static const _size = Size(200, 80);
  static double get aspectRatio => _size.aspectRatio;

  static final _capsule = RRect.fromRectAndRadius(
    const Rect.fromLTWH(24, 24, 152, 32),
    const Radius.circular(16),
  );

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.width / _size.width, size.height / _size.height)
      ..drawRect(Offset.zero & _size, Paint()..color = colors.bg);
    _paintCovers(canvas);

    final center = _capsule.center;
    canvas
      ..save()
      ..clipRRect(_capsule);
    switch (tier) {
      case GlassTier.refract:
        // 一圈圈往內，越靠邊縮得越多：邊緣把外面的東西折進來，中間不變。
        const steps = 14;
        for (var i = 0; i < steps; i++) {
          final edge = 1 - i / (steps - 1);
          final scale = 1 - .22 * edge * edge;
          canvas
            ..save()
            ..clipRRect(_capsule.deflate(i * .9))
            // 一圈合成一次，圈與圈之間才沒有縫。
            ..saveLayer(_capsule.outerRect, Paint())
            ..drawRRect(_capsule, Paint()..color = colors.bg)
            ..translate(center.dx, center.dy)
            ..scale(1 - (1 - scale) * .5, scale)
            ..translate(-center.dx, -center.dy);
          _paintCovers(canvas);
          canvas
            ..restore()
            ..restore();
        }
      case GlassTier.standard:
        canvas.drawRRect(_capsule, Paint()..color = colors.bg);
        _paintCovers(canvas, blur: 6);
      case GlassTier.minimal:
        break;
    }
    canvas
      ..drawRRect(
        _capsule,
        Paint()
          ..color = tier == GlassTier.minimal
              ? colors.glassSolid
              : colors.glassSolid.withValues(
                  alpha: tier == GlassTier.refract ? .16 : .45,
                ),
      )
      ..restore();

    final rim = _capsule.deflate(.5);
    canvas.drawRRect(
      rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = tier == GlassTier.refract ? 1.4 : .6
        ..shader = tier == GlassTier.refract
            // 邊光左上最亮、右下次之，中間斷開（`DESIGN.md` 6.4）。
            ? ui.Gradient.linear(
                rim.outerRect.topLeft,
                rim.outerRect.bottomRight,
                const [
                  Color(0xF2FFFFFF),
                  Color(0x1AFFFFFF),
                  Color(0x1AFFFFFF),
                  Color(0xB3FFFFFF),
                ],
                const [0, .4, .6, 1],
              )
            : null
        // 有 shader 時只取這個顏色的透明度。
        ..color = tier == GlassTier.refract
            ? const Color(0xFFFFFFFF)
            : colors.sepStrong,
    );
    // 膠囊上的字：封面與曲名。
    final ink = tier == GlassTier.refract
        ? const Color(0xFFFFFFFF)
        : colors.glassInk;
    _block(canvas, const Rect.fromLTWH(40, 38, 30, 4), 2, ink);
    canvas.drawCircle(const Offset(160, 40), 4, Paint()..color = ink);
  }

  static void _paintCovers(Canvas canvas, {double blur = 0}) {
    if (blur > 0) {
      canvas.saveLayer(
        null,
        Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
      );
    }
    for (var i = 0; i < _covers.length; i++) {
      _block(
        canvas,
        Rect.fromLTWH(-14 + i * 47, 19, 42, 42),
        5,
        _covers[(i + 3) % _covers.length],
      );
    }
    if (blur > 0) canvas.restore();
  }

  @override
  bool shouldRepaint(GlassPreview old) =>
      old.tier != tier || old.colors != colors;
}
