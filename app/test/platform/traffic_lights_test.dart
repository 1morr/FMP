import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/traffic_lights.dart';

/// 燈位經 `fmp/window` 的 `setTrafficLights` 告訴 macOS 原生端，只送一次：每種寬度與
/// 每一頁都是同一個位置。
void main() {
  const channel = MethodChannel('fmp/window');
  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
  late List<Object?> sent;

  /// 原生端收到燈位時回的：現在是不是全螢幕。
  FutureOr<bool?> startsFullScreen;

  setUp(() {
    sent = [];
    startsFullScreen = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'setTrafficLights') sent.add(call.arguments);
          return startsFullScreen;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Widget app(Widget home) => TrafficLights(
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Align(alignment: Alignment.topLeft, child: home),
    ),
  );

  testWidgets('places the lights once, right after the first frame', (
    tester,
  ) async {
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pumpWidget(app(const Placeholder()));
    expect(sent, [
      {'x': 18.0, 'y': 22.0},
    ]);
  }, variant: macOS);

  testWidgets('other platforms send nothing', (tester) async {
    await tester.pumpWidget(app(const SizedBox()));
    expect(sent, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  /// 原生端進出全螢幕時送來的。
  Future<void> fullScreen(WidgetTester tester, bool value) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'fmp/window',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('setFullScreen', value),
        ),
        null,
      );

  const gap = TrafficLightsGap(shown: 54, hidden: 8);
  double height(WidgetTester tester) =>
      tester.getSize(find.byType(TrafficLightsGap)).height;

  testWidgets('full screen takes the room for the lights away gradually, and '
      'gives it back when it ends', (tester) async {
    await tester.pumpWidget(app(gap));
    expect(height(tester), 54);

    await fullScreen(tester, true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));
    expect(height(tester), inExclusiveRange(8, 54));
    await tester.pumpAndSettle();
    expect(height(tester), 8);

    await fullScreen(tester, false);
    await tester.pumpAndSettle();
    expect(height(tester), 54);
  }, variant: macOS);

  testWidgets('an app that starts in full screen learns it with the first '
      'lights spot', (tester) async {
    startsFullScreen = true;
    await tester.pumpWidget(app(gap));
    await tester.pumpAndSettle();
    expect(height(tester), 8);
  }, variant: macOS);

  testWidgets('a late answer to a lights spot does not undo a newer '
      'setFullScreen', (tester) async {
    final answer = Completer<bool?>();
    startsFullScreen = answer.future;
    await tester.pumpWidget(app(gap));
    await fullScreen(tester, true);
    answer.complete(false);
    await tester.pumpAndSettle();
    expect(height(tester), 8);
  }, variant: macOS);

  testWidgets('no room for the lights where the system draws none', (
    tester,
  ) async {
    await tester.pumpWidget(app(gap));
    expect(height(tester), 8);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
