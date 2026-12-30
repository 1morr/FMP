import 'dart:math' as math;

import 'package:fmp/platform/interface_scale.dart';
import 'package:material_ui/material_ui.dart';

/// 一條直的細線（分隔線），佔 [thickness]，另一個方向撐滿。
///
/// 介面放大後線會落在兩個像素之間，同樣的線有的一個像素、有的糊成兩個，拖動視窗時就
/// 一直閃，所以對齊螢幕的像素畫；100% 時照原樣畫。
class Hairline extends LeafRenderObjectWidget {
  const Hairline({
    super.key,
    this.axis = Axis.horizontal,
    this.thickness = .5,
    required this.color,
  });

  /// 線往哪個方向長。
  final Axis axis;
  final double thickness;
  final Color color;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHairline(
    axis: axis,
    thickness: thickness,
    color: color,
    snapTo: _ratio(context),
  );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) => (renderObject as _RenderHairline)
    ..axis = axis
    ..thickness = thickness
    ..color = color
    ..snapTo = _ratio(context);

  static double? _ratio(BuildContext context) => InterfaceScale.of(context) == 1
      ? null
      : MediaQuery.devicePixelRatioOf(context);
}

class _RenderHairline extends RenderBox {
  _RenderHairline({
    required this._axis,
    required this._thickness,
    required this._color,
    required this._snapTo,
  });

  Axis _axis;
  set axis(Axis value) {
    if (value == _axis) return;
    _axis = value;
    markNeedsLayout();
  }

  double _thickness;
  set thickness(double value) {
    if (value == _thickness) return;
    _thickness = value;
    markNeedsLayout();
  }

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  /// 一個邏輯像素等於幾個實體像素；null 是不對齊。
  double? _snapTo;
  set snapTo(double? value) {
    if (value == _snapTo) return;
    _snapTo = value;
    markNeedsPaint();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(
    _axis == Axis.horizontal
        ? Size(constraints.hasBoundedWidth ? double.infinity : 0, _thickness)
        : Size(_thickness, constraints.hasBoundedHeight ? double.infinity : 0),
  );

  @override
  void performLayout() => size = computeDryLayout(constraints);

  @override
  void paint(PaintingContext context, Offset offset) {
    final rect = offset & size;
    final ratio = _snapTo;
    final at = ratio == null
        ? null
        : MatrixUtils.getAsTranslation(getTransformTo(null));
    if (ratio == null || at == null) {
      context.canvas.drawRect(rect, Paint()..color = _color);
      return;
    }
    final horizontal = _axis == Axis.horizontal;
    final start = (horizontal ? at.dy : at.dx) * ratio;
    final pixels = _thickness * ratio;
    final moved = (start.roundToDouble() - start) / ratio;
    final width = math.max(1, pixels.round()) / ratio;
    context.canvas.drawRect(
      horizontal
          ? Rect.fromLTWH(rect.left, rect.top + moved, rect.width, width)
          : Rect.fromLTWH(rect.left + moved, rect.top, width, rect.height),
      // 不到一個像素的線（1 倍的螢幕）畫一個像素、照比例淡一點。
      Paint()..color = _color.withValues(alpha: _color.a * math.min(1, pixels)),
    );
  }
}
