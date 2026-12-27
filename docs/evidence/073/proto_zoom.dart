// PROTOTYPE：整個介面放大。改的是「一個邏輯像素等於幾個實體像素」，版面、字、
// 玻璃一起變大，不是把畫面拉大。
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

final zoom = ValueNotifier<double>(1);
final floatSettings = ValueNotifier<bool>(false);

/// 0 是手動；1 是跟著視窗連續放大；2 是分級（每 10% 一級）。
int autoMode = 0;
double autoMax = 1.4;

/// 1440×810 以下照 100%；寬高都要夠才放大，到 2560×1300 是 [autoMax]。
double autoZoom(Size window) {
  final w = (window.width - 1440) / (2560 - 1440);
  final h = (window.height - 810) / (1300 - 810);
  final t = (w < h ? w : h).clamp(0.0, 1.0);
  final z = 1 + t * (autoMax - 1);
  return autoMode == 2 ? (z * 10 + 1e-6).floor() / 10 : z;
}

VoidCallback? openFloat;

class ZoomBinding extends WidgetsFlutterBinding {
  static void ensure() => ZoomBinding();

  @override
  void initInstances() {
    super.initInstances();
    platformDispatcher.onPointerDataPacket = _onPointers;
  }

  void _onPointers(ui.PointerDataPacket packet) {
    for (final event in PointerEventConverter.expand(
      packet.data,
      (id) => (platformDispatcher.view(id: id)?.devicePixelRatio ?? 1) * zoom.value,
    )) {
      handlePointerEvent(event);
    }
  }

  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) {
    final view = renderView.flutterView;
    final physical = BoxConstraints.fromViewConstraints(view.physicalConstraints);
    if (autoMode != 0 && view.physicalSize.width > 0) {
      zoom.value = autoZoom(view.physicalSize / view.devicePixelRatio);
    }
    final ratio = view.devicePixelRatio * zoom.value;
    return ViewConfiguration(
      physicalConstraints: physical,
      logicalConstraints: physical / ratio,
      devicePixelRatio: ratio,
    );
  }

  void setZoom(double value) {
    zoom.value = value;
    handleMetricsChanged();
  }
}

/// 放大後，MediaQuery 也要跟著換成新的邏輯大小。
class ZoomedMedia extends StatelessWidget {
  const ZoomedMedia({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: zoom,
    builder: (context, z, child) {
      final m = MediaQuery.of(context);
      return MediaQuery(
        data: m.copyWith(
          size: m.size / z,
          devicePixelRatio: m.devicePixelRatio * z,
          padding: m.padding / z,
          viewPadding: m.viewPadding / z,
          viewInsets: m.viewInsets / z,
        ),
        child: child!,
      );
    },
    child: child,
  );
}
