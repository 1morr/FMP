import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

/// 按住 [child]（一塊玻璃）時放大一點、朝手指的方向微微移動，放開彈回來（根目錄
/// `DESIGN.md` 第 8 節）；減少動態效果時不變形。
///
/// 整塊一起變，不用 `liquid_glass_easy` 的 `touch.flex`：它只改自己那片鏡片的
/// 大小，`Glass` 的裁切、邊光、陰影與字都在鏡片外面，會和它裂開。只有按著與彈回
/// 的途中才畫，平常不排任何一格。
class GlassFlex extends StatefulWidget {
  const GlassFlex({super.key, required this.child});

  final Widget child;

  /// 每一邊多出來的合起來最多這麼多。
  static const grow = 5.0;

  /// 長條的高度最多放大這個比例，不然字會被拉高。
  static const _barGrow = .04;

  /// 最多朝手指移多遠，與拖到多遠時差不多到頂。
  static const lean = 9.0;
  static const _reach = 48.0;

  @override
  State<GlassFlex> createState() => _GlassFlexState();
}

class _GlassFlexState extends State<GlassFlex>
    with SingleTickerProviderStateMixin {
  /// 0 是平常的樣子，1 是按住。
  late final _press = AnimationController.unbounded(vsync: this);

  int? _pointer;
  Offset _from = Offset.zero;
  Offset _pull = Offset.zero;

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null || FmpMotion.reduced(context)) return;
    _pointer = event.pointer;
    _from = event.position;
    _pull = Offset.zero;
    _press.animateTo(1, duration: FmpMotion.fast, curve: FmpMotion.outCurve);
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final drag = event.position - _from;
    final far = drag.distance;
    if (far == 0) return;
    final amount = 1 - math.exp(-far / GlassFlex._reach);
    setState(() => _pull = drag / far * (GlassFlex.lean * amount));
  }

  void _up(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _press.animateTo(
      0,
      duration: FmpMotion.spring,
      curve: FmpMotion.springCurve,
    );
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _up,
    child: AnimatedBuilder(
      animation: _press,
      builder: (context, child) =>
          _Flexed(amount: _press.value, pull: _pull, child: child!),
      child: widget.child,
    ),
  );
}

/// 放大是固定的像素，要看 [child] 排出來多大，所以在畫的時候才算。
class _Flexed extends SingleChildRenderObjectWidget {
  const _Flexed({
    required this.amount,
    required this.pull,
    required super.child,
  });

  final double amount;
  final Offset pull;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFlexed(amount, pull);

  @override
  void updateRenderObject(BuildContext context, _RenderFlexed renderObject) =>
      renderObject.set(amount, pull);
}

class _RenderFlexed extends RenderProxyBox {
  _RenderFlexed(this._amount, this._pull);

  double _amount;
  Offset _pull;

  void set(double amount, Offset pull) {
    if (amount == _amount && pull == _pull) return;
    _amount = amount;
    _pull = pull;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  /// null 是平常的樣子。
  Matrix4? get _transform {
    if (_amount == 0 || size.isEmpty) return null;
    double scale(double side, double other) =>
        1 +
        math.min(
              GlassFlex.grow / side,
              side < other / 2 ? GlassFlex._barGrow : double.infinity,
            ) *
            _amount;
    final center = size.center(Offset.zero);
    final moved = center + _pull * _amount;
    return Matrix4.translationValues(moved.dx, moved.dy, 0)
      ..scaleByDouble(
        scale(size.width, size.height),
        scale(size.height, size.width),
        1,
        1,
      )
      ..translateByDouble(-center.dx, -center.dy, 0, 1);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_transform case final flexed?) transform.multiply(flexed);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _transform,
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );

  @override
  void paint(PaintingContext context, Offset offset) {
    final transform = _transform;
    if (transform == null) {
      layer = null;
      return super.paint(context, offset);
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      transform,
      super.paint,
      oldLayer: layer as TransformLayer?,
    );
  }
}
