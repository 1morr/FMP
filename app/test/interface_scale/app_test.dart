import 'package:flutter/foundation.dart';

import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/platform/traffic_lights.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/nav_rail.dart';
import 'package:fmp/ui/shell/phone_dock.dart';
import 'package:material_ui/material_ui.dart';

import '../support/shell.dart';

/// 整個 App 跟著視窗放大：設定、紅綠燈、Windows 的視窗鈕。
void main() {
  const channel = MethodChannel('fmp/window');
  late List<MethodCall> calls;

  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> start(
    WidgetTester tester,
    Size window, {
    TargetPlatform platform = TargetPlatform.macOS,
    Map<String, String> saved = const {},
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view
      ..physicalSize = window
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      buildRoot(overrides: [savedSettingsProvider.overrideWithValue(saved)]),
    );
    await tester.pumpAndSettle();
  }

  Future<void> resize(WidgetTester tester, Size window) async {
    tester.view.physicalSize = window;
    await tester.pumpAndSettle();
  }

  double scale(WidgetTester tester) =>
      InterfaceScale.of(tester.element(find.byType(Navigator).first));

  List<Offset> lights() => [
    for (final call in calls)
      if (call.method == 'setTrafficLights')
        Offset(
          (call.arguments as Map)['x'] as double,
          (call.arguments as Map)['y'] as double,
        ),
  ];

  testWidgets('grows with the window and comes back', (tester) async {
    await start(tester, const Size(1440, 810));
    expect(scale(tester), 1);
    await resize(tester, const Size(2000, 1055));
    expect(scale(tester), closeTo(1.1, 1e-9));
    await resize(tester, const Size(2560, 1440));
    expect(scale(tester), closeTo(1.2, 1e-9));
    await resize(tester, const Size(1440, 810));
    expect(scale(tester), 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a window that zooms by itself goes straight to its last size', (
    tester,
  ) async {
    await start(tester, const Size(1440, 810));
    Future<void> goingTo(Object? size) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall('resizingTo', size)),
          (_) {},
        );
    await goingTo({'width': 2560.0, 'height': 1320.0});
    for (final width in [1440.0, 1700.0, 2100.0, 2560.0]) {
      tester.view.physicalSize = Size(width, 1320);
      await tester.pump();
      expect(scale(tester), closeTo(1.2, 1e-9), reason: '$width');
      expect(
        tester.binding.renderViews.single.configuration.devicePixelRatio,
        closeTo(1.2, 1e-9),
      );
    }
    await goingTo(null);
    await tester.pumpAndSettle();
    expect(scale(tester), closeTo(1.2, 1e-9));
    await resize(tester, const Size(1440, 810));
    expect(scale(tester), 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the system text size still counts', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await start(tester, const Size(2560, 1440));
    final context = tester.element(find.byType(Navigator).first);
    expect(MediaQuery.textScalerOf(context).scale(10), 15);
    debugDefaultTargetPlatformOverride = null;
  });

  group('the setting', () {
    testWidgets('picks a fixed size that stops following the window', (
      tester,
    ) async {
      await start(tester, const Size(2560, 1440));
      await openDestination(tester, Destination.settings);
      await tester.pumpAndSettle();
      expect(find.text('介面大小'), findsOneWidget);
      await tester.tap(find.text('自動'));
      await tester.pumpAndSettle();
      for (final label in ['100%', '110%', '120%', '130%', '140%']) {
        expect(find.text(label), findsOneWidget);
      }
      await tester.tap(find.text('140%'));
      await tester.pumpAndSettle();
      expect(scale(tester), 1.4);
      expect(find.text('140%'), findsOneWidget);
      await resize(tester, const Size(1440, 810));
      expect(scale(tester), 1.4);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Navigator).first),
      );
      expect(container.read(interfaceSizeProvider), InterfaceSize.percent140);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a saved size counts from the first frame', (tester) async {
      await start(
        tester,
        const Size(2560, 1440),
        saved: {'appearance.interfaceSize': '110'},
      );
      expect(scale(tester), 1.1);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a size that does not fit never brings the phone layout', (
      tester,
    ) async {
      await start(
        tester,
        const Size(700, 700),
        saved: {'appearance.interfaceSize': '140'},
      );
      expect(find.byType(NavRail), findsOneWidget);
      expect(find.byType(PhoneDock), findsNothing);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    for (final (name, size) in [
      ('phones', const Size(390, 844)),
      ('tablets', const Size(1366, 1024)),
    ]) {
      testWidgets('$name do not have it and are not scaled', (tester) async {
        await start(
          tester,
          size,
          platform: TargetPlatform.iOS,
          saved: {'appearance.interfaceSize': '140'},
        );
        await openDestination(tester, Destination.settings);
        await tester.pumpAndSettle();
        expect(find.text('語言'), findsOneWidget);
        expect(find.text('介面大小'), findsNothing);
        expect(scale(tester), 1);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });

  group('the traffic lights', () {
    /// 三顆燈的中心，換成放大後的座標。
    double lightsCentre(WidgetTester tester) =>
        (lights().last & const Size(60, 14)).center.dx / scale(tester);

    testWidgets('do not move while the interface follows the window', (
      tester,
    ) async {
      await start(tester, const Size(360, 720));
      for (final window in [
        const Size(900, 720),
        const Size(1440, 810),
        const Size(1800, 1000),
        const Size(2560, 1440),
        const Size(1440, 810),
      ]) {
        await resize(tester, window);
      }
      expect(lights(), [trafficLightsOrigin]);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('stay in the middle of the rail at a fixed size, without '
        'moving while the window is dragged', (tester) async {
      await start(
        tester,
        const Size(1100, 800),
        saved: {'appearance.interfaceSize': '140'},
      );
      expect(
        lightsCentre(tester),
        closeTo(tester.getCenter(find.byType(NavRail)).dx, 1e-6),
      );
      for (final width in [841.0, 1000.0, 1700.0, 2560.0]) {
        await resize(tester, Size(width, 800));
      }
      expect(lights(), hasLength(1));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('follow the rail only where a fixed size does not fit', (
      tester,
    ) async {
      await start(
        tester,
        const Size(840, 800),
        saved: {'appearance.interfaceSize': '140'},
      );
      for (final width in [800.0, 700.0, 620.0]) {
        final before = lights().length;
        await resize(tester, Size(width, 800));
        expect(lights(), hasLength(before + 1));
        expect(
          lightsCentre(tester),
          closeTo(tester.getCenter(find.byType(NavRail)).dx, 1e-6),
        );
      }
      await resize(tester, const Size(500, 800));
      expect(lights().last, trafficLightsOrigin);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  /// 從引擎的入口送滑鼠事件：[at] 是視窗上的點，和系統給的一樣。
  void mouse(
    WidgetTester tester,
    ui.PointerChange change,
    Offset at, {
    bool down = false,
    double dx = 0,
    double wheel = 0,
  }) => tester.binding.platformDispatcher.onPointerDataPacket!(
    ui.PointerDataPacket(
      data: [
        ui.PointerData(
          viewId: tester.view.viewId,
          change: change,
          kind: ui.PointerDeviceKind.mouse,
          signalKind: wheel == 0 ? null : ui.PointerSignalKind.scroll,
          physicalX: at.dx,
          physicalY: at.dy,
          physicalDeltaX: dx,
          scrollDeltaY: wheel,
          buttons: down ? 1 : 0,
        ),
      ],
    ),
  );

  testWidgets('the top still drags the window, and a double click zooms it', (
    tester,
  ) async {
    await start(tester, const Size(2560, 1440));
    List<String> methods() => [
      for (final call in calls)
        if (call.method != 'setTrafficLights') call.method,
    ];
    // 側欄頂端的空白處，紅綠燈右邊。放大前這一條到離頂 62，放大後更高。
    const top = Offset(180, 66);
    mouse(tester, ui.PointerChange.add, top);
    for (var i = 0; i < 2; i++) {
      mouse(tester, ui.PointerChange.down, top, down: true);
      mouse(tester, ui.PointerChange.up, top);
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(methods(), ['zoom']);
    await tester.pump(const Duration(seconds: 1));

    calls.clear();
    mouse(tester, ui.PointerChange.down, top, down: true);
    for (var x = 4.0; x <= 40; x += 4) {
      final at = top + Offset(x, 0);
      mouse(tester, ui.PointerChange.move, at, down: true, dx: 4);
    }
    mouse(tester, ui.PointerChange.up, top + const Offset(40, 0));
    mouse(tester, ui.PointerChange.remove, top + const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(methods(), ['startDrag']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the wheel scrolls a page as far as the hand moved it', (
    tester,
  ) async {
    await start(
      tester,
      const Size(1200, 672),
      saved: {'appearance.interfaceSize': '120'},
    );
    await openDestination(tester, Destination.settings);
    await tester.pumpAndSettle();
    final page = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .firstWhere((s) => s.position.maxScrollExtent > 60);
    final box = page.context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(box.size.center(Offset.zero)) * scale(tester);
    mouse(tester, ui.PointerChange.add, at);
    mouse(tester, ui.PointerChange.hover, at, wheel: 60);
    mouse(tester, ui.PointerChange.remove, at);
    await tester.pumpAndSettle();
    expect(page.position.pixels * scale(tester), closeTo(60, 1e-3));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Windows is told where the enlarged maximise button is', (
    tester,
  ) async {
    await start(
      tester,
      const Size(1440, 810),
      platform: TargetPlatform.windows,
    );
    List<Map<Object?, Object?>> rects() => [
      for (final call in calls)
        if (call.method == 'setMaximizeButtonRect') call.arguments as Map,
    ];
    expect(rects().single, {
      'right': 46.0,
      'top': 0.0,
      'width': 46.0,
      'height': 32.0,
    });
    await resize(tester, const Size(2560, 1440));
    expect(rects().last['right'], closeTo(55.2, 1e-6));
    expect(rects().last['width'], closeTo(55.2, 1e-6));
    expect(rects().last['height'], closeTo(38.4, 1e-6));
    debugDefaultTargetPlatformOverride = null;
  });
}
