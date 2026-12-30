import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:material_ui/material_ui.dart';

/// 放大之後，作業系統給的位置要落在看到的東西上。事件從引擎的入口送
/// （實體像素），不用 `tester.tap`：那個給的已經是換算好的座標。
void main() {
  const dpr = 2.0;

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    Size window = const Size(2560, 1440),
    double? fixed,
  }) async {
    tester.view
      ..devicePixelRatio = dpr
      ..physicalSize = window * dpr;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      InterfaceScale(
        fixed: fixed,
        child: Directionality(textDirection: TextDirection.ltr, child: child),
      ),
    );
  }

  void send(WidgetTester tester, List<ui.PointerData> data) =>
      tester.binding.platformDispatcher.onPointerDataPacket!(
        ui.PointerDataPacket(data: data),
      );

  ui.PointerData mouse(
    WidgetTester tester,
    ui.PointerChange change,
    Offset window, {
    Offset delta = Offset.zero,
    bool down = false,
    Offset? scroll,
  }) => ui.PointerData(
    viewId: tester.view.viewId,
    change: change,
    kind: ui.PointerDeviceKind.mouse,
    signalKind: scroll == null ? null : ui.PointerSignalKind.scroll,
    physicalX: window.dx * dpr,
    physicalY: window.dy * dpr,
    physicalDeltaX: delta.dx * dpr,
    physicalDeltaY: delta.dy * dpr,
    scrollDeltaX: (scroll?.dx ?? 0) * dpr,
    scrollDeltaY: (scroll?.dy ?? 0) * dpr,
    buttons: down ? kPrimaryButton : 0,
  );

  testWidgets('the page is laid out smaller and drawn at more pixels', (
    tester,
  ) async {
    late MediaQueryData media;
    late double scale;
    await show(
      tester,
      Builder(
        builder: (context) {
          media = MediaQuery.of(context);
          scale = InterfaceScale.of(context);
          return const SizedBox.expand(key: Key('page'));
        },
      ),
    );
    expect(scale, closeTo(1.2, 1e-9));
    expect(media.size.width, closeTo(2560 / 1.2, 1e-6));
    expect(media.devicePixelRatio, closeTo(2.4, 1e-9));
    expect(
      tester.getSize(find.byKey(const Key('page'))).width,
      closeTo(2560 / 1.2, 1e-6),
    );
    final view = tester.binding.renderViews.single;
    expect(view.configuration.devicePixelRatio, closeTo(2.4, 1e-9));
    expect(
      view.configuration.toPhysicalSize(view.size),
      const Size(5120, 2880),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('up to 1440x810 the configuration is the ordinary one', (
    tester,
  ) async {
    await show(tester, const SizedBox(), window: const Size(1440, 810));
    final view = tester.binding.renderViews.single;
    expect(view.configuration, ViewConfiguration.fromView(tester.view));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('phones and tablets are never scaled', (tester) async {
    late double scale;
    await show(
      tester,
      Builder(
        builder: (context) {
          scale = InterfaceScale.of(context);
          return const SizedBox();
        },
      ),
      fixed: 1.4,
    );
    expect(scale, 1);
    expect(tester.binding.renderViews.single.configuration.devicePixelRatio, 2);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('clicks, right clicks, drags and the wheel land where they are '
      'seen', (tester) async {
    final taps = <Offset>[];
    final rights = <Offset>[];
    var dragged = Offset.zero;
    var wheel = Offset.zero;
    await show(
      tester,
      Align(
        alignment: Alignment.bottomRight,
        child: Listener(
          onPointerSignal: (event) =>
              wheel += (event as PointerScrollEvent).scrollDelta,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => taps.add(d.localPosition),
            onSecondaryTapUp: (d) => rights.add(d.globalPosition),
            onPanUpdate: (d) => dragged += d.delta,
            child: const SizedBox.square(dimension: 100),
          ),
        ),
      ),
    );
    // 右下角 100 見方，在視窗上是 120 見方；(2446, 1326) 是離它左上角各 6。
    const at = Offset(2446, 1326);
    send(tester, [
      mouse(tester, ui.PointerChange.add, at),
      mouse(tester, ui.PointerChange.down, at, down: true),
      mouse(tester, ui.PointerChange.up, at),
    ]);
    await tester.pump(kDoubleTapTimeout);
    expect(taps.single.dx, closeTo(5, 1e-3));
    expect(taps.single.dy, closeTo(5, 1e-3));

    send(tester, [
      ui.PointerData(
        viewId: tester.view.viewId,
        change: ui.PointerChange.down,
        kind: ui.PointerDeviceKind.mouse,
        physicalX: at.dx * dpr,
        physicalY: at.dy * dpr,
        buttons: kSecondaryButton,
      ),
      mouse(tester, ui.PointerChange.up, at),
    ]);
    expect(rights.single.dx, closeTo(2446 / 1.2, 1e-3));

    send(tester, [
      mouse(tester, ui.PointerChange.hover, at, scroll: const Offset(0, 60)),
    ]);
    expect(wheel.dy, closeTo(50, 1e-3));

    send(tester, [
      mouse(tester, ui.PointerChange.down, at, down: true),
      for (var i = 1; i <= 10; i++)
        mouse(
          tester,
          ui.PointerChange.move,
          at + Offset(6.0 * i, 0),
          delta: const Offset(6, 0),
          down: true,
        ),
      mouse(tester, ui.PointerChange.up, at + const Offset(60, 0)),
    ]);
    // 60 點的手勢是 50 個邏輯像素；認出拖動以前走的那一段不算進 delta。
    expect(dragged.dx, inInclusiveRange(20, 50.001));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('what lights up under a still mouse follows a size change', (
    tester,
  ) async {
    String? hovered;
    Widget page() => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      textDirection: TextDirection.ltr,
      children: [
        for (final name in ['a', 'b'])
          MouseRegion(
            onEnter: (_) => hovered = name,
            child: const SizedBox.square(dimension: 100),
          ),
      ],
    );
    await show(tester, page(), fixed: 1);
    send(tester, [
      mouse(tester, ui.PointerChange.add, const Offset(110, 50)),
      mouse(tester, ui.PointerChange.hover, const Offset(110, 50)),
    ]);
    await tester.pump();
    expect(hovered, 'b');
    await show(tester, page(), fixed: 1.2);
    await tester.pump();
    await tester.pump();
    expect(hovered, 'a');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('the input method is told where the text is on the window', (
    tester,
  ) async {
    final transforms = <List<double>>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.allMessagesHandler = (channel, handler, message) {
      if (channel == SystemChannels.textInput.name && message != null) {
        final call = SystemChannels.textInput.codec.decodeMethodCall(message);
        if (call.method == 'TextInput.setEditableSizeAndTransform') {
          transforms.add([
            for (final v in (call.arguments as Map)['transform'] as List)
              (v as num).toDouble(),
          ]);
        }
      }
      return handler?.call(message) ?? Future.value();
    };
    addTearDown(() => messenger.allMessagesHandler = null);
    // 測試平常把輸入法換成假的；要看真的送出去的訊息，先拿掉。
    tester.testTextInput.unregister();
    addTearDown(tester.testTextInput.register);

    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await show(
      tester,
      MediaQuery(
        data: const MediaQueryData(),
        child: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 100, top: 50),
            child: SizedBox(
              width: 200,
              child: EditableText(
                controller: controller,
                focusNode: focus,
                style: const TextStyle(fontSize: 14),
                cursorColor: const Color(0xff000000),
                backgroundCursorColor: const Color(0xff000000),
              ),
            ),
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    await tester.pump();
    expect(transforms, isNotEmpty);
    final sent = Matrix4.fromList(transforms.last);
    final corner = MatrixUtils.transformPoint(sent, Offset.zero);
    expect(corner.dx, closeTo(120, 1e-3));
    expect(corner.dy, closeTo(60, 1e-3));
    expect(
      MatrixUtils.transformPoint(sent, const Offset(10, 0)).dx,
      closeTo(132, 1e-3),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
