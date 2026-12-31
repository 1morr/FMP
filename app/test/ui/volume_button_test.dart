import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/volume.dart';
import 'package:fmp/ui/now_playing/volume_button.dart';
import 'package:material_ui/material_ui.dart';

import '../support/motion.dart' as motion;

/// 喇叭鈕（決定 0149）：滑鼠移上去出現滑桿、拖動、滾輪、鍵盤與靜音。
void main() {
  late ProviderContainer container;
  final button = find.byKey(const Key('volume-button'));
  final slider = find.byKey(const Key('volume-slider'));

  Volume volume() => container.read(volumeProvider);
  FmpIcons icon(WidgetTester tester) =>
      tester.widget<FmpIcon>(find.byType(FmpIcon)).icon;

  Future<void> open(WidgetTester tester) async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    addTearDown(
      () => LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale),
    );
    container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildTheme(
              brightness: Brightness.dark,
              density: Density.pointer,
            ),
            home: const Center(
              // 播放列：高 64，喇叭右邊還有別的。
              child: VolumeEdge(
                key: Key('edge'),
                child: SizedBox(
                  width: 400,
                  height: 64,
                  child: Padding(
                    padding: EdgeInsets.only(right: 54),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: VolumeButton(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<TestGesture> mouse(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    return mouse;
  }

  Future<void> rest(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 400)).then((_) => tester.pump());

  testWidgets('the slider shows while the mouse is on the button or on it, '
      'and fades away after the mouse leaves', (tester) async {
    await open(tester);
    expect(slider, findsNothing);
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(button));
    await rest(tester);
    expect(slider, findsOneWidget);
    await pointer.moveTo(tester.getCenter(slider));
    await rest(tester);
    await rest(tester);
    expect(slider, findsOneWidget);

    await pointer.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 200));
    // 淡出到一半，還在但點不到。
    await tester.pump(const Duration(milliseconds: 80));
    expect(slider, findsOneWidget);
    expect(slider.hitTestable(), findsNothing);
    await rest(tester);
    expect(slider, findsNothing);
  });

  testWidgets('a slow walk from the button to either end of '
      'the slider never closes it', (tester) async {
    await open(tester);
    final pointer = await mouse(tester);
    final from = tester.getCenter(button);
    await pointer.moveTo(from);
    await rest(tester);
    final box = tester.getRect(slider);
    for (final end in [box.center, box.topLeft, box.bottomRight]) {
      await pointer.moveTo(from);
      final to = Offset.lerp(end, box.center, .05)!;
      // 先直直往上、再往旁邊：一步 4 點，一共約半秒。
      for (final (a, b) in [
        (from, Offset(from.dx, box.center.dy)),
        (Offset(from.dx, box.center.dy), to),
      ]) {
        final steps = ((b - a).distance / 4).ceil();
        for (var i = 1; i <= steps; i++) {
          await pointer.moveTo(Offset.lerp(a, b, i / steps)!);
          await tester.pump(const Duration(milliseconds: 16));
          expect(slider.hitTestable(), findsOneWidget);
        }
      }
    }
  });

  testWidgets('the slider lines up with the right end of the bar, 8 above it, '
      'and stays inside the window', (tester) async {
    await open(tester);
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(button));
    await rest(tester);
    await rest(tester);
    final glass = tester.getRect(find.byType(Glass));
    final bar = tester.getRect(find.byKey(const Key('edge')));
    expect(glass.size, VolumeButton.panel);
    expect(glass.right, bar.right);
    expect(glass.bottom, bar.top - 8);

    tester.view.physicalSize = const Size(100, 300) * 3;
    addTearDown(tester.view.reset);
    await rest(tester);
    expect(tester.getRect(find.byType(Glass)).left, 8);
  });

  testWidgets('dragging follows at once and keeps the slider when the mouse '
      'wanders off', (tester) async {
    await open(tester);
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(button));
    await rest(tester);
    final box = tester.getRect(slider);
    await pointer.down(box.center);
    expect(volume().level, closeTo(.5, .02));
    await pointer.moveTo(Offset(box.left + box.width * .75, box.top - 300));
    expect(volume().level, closeTo(.75, .02));
    await rest(tester);
    await rest(tester);
    expect(slider, findsOneWidget);
    await pointer.up();
    await rest(tester);
    await rest(tester);
    expect(slider, findsNothing);
    expect(volume().level, closeTo(.75, .02));
  });

  testWidgets('dragging to the end mutes, and unmuting goes back to where '
      'the drag began', (tester) async {
    await open(tester);
    await container.read(volumeProvider.notifier).setLevel(.6);
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(button));
    await rest(tester);
    final box = tester.getRect(slider);
    await pointer.down(box.center);
    await pointer.moveTo(box.centerLeft.translate(-40, 0));
    await pointer.up();
    expect(volume(), const Volume(.6, muted: true));
    await tester.tap(button);
    expect(volume(), const Volume(.6));
  });

  testWidgets('a click mutes, another restores; the icon tells loud, quiet '
      'and muted apart', (tester) async {
    await open(tester);
    expect(icon(tester), FmpIcons.volumeHigh);
    await container.read(volumeProvider.notifier).setLevel(.3);
    await tester.pump();
    expect(icon(tester), FmpIcons.volumeLow);
    await tester.tap(button);
    await tester.pump();
    expect(icon(tester), FmpIcons.volumeMuted);
    expect(volume().gain, 0);
    await tester.tap(button);
    await tester.pump();
    expect(icon(tester), FmpIcons.volumeLow);
    expect(volume(), const Volume(.3));
  });

  testWidgets('the wheel and the trackpad change it', (tester) async {
    await open(tester);
    await container.read(volumeProvider.notifier).setLevel(.5);
    final at = tester.getCenter(button);
    final wheel = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(wheel.hover(at));
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, -100)));
    expect(volume().level, .55);
    await tester.sendEventToBinding(wheel.scroll(const Offset(0, 100)));
    expect(volume().level, .5);
    final pad = TestPointer(2, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(pad.panZoomStart(at));
    await tester.sendEventToBinding(
      pad.panZoomUpdate(at, pan: const Offset(0, 25)),
    );
    expect(volume().level, .53);
    await tester.sendEventToBinding(pad.panZoomEnd());
    await rest(tester);
  });

  testWidgets('a slow trackpad scroll adds up', (tester) async {
    await open(tester);
    await container.read(volumeProvider.notifier).setLevel(.5);
    final pad = TestPointer(2, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(pad.panZoomStart(tester.getCenter(button)));
    for (var i = 1; i <= 50; i++) {
      await tester.sendEventToBinding(
        pad.panZoomUpdate(tester.getCenter(button), pan: Offset(0, i * 2)),
      );
    }
    expect(volume().level, closeTo(.62, .011));
    await tester.sendEventToBinding(pad.panZoomEnd());
    await rest(tester);
  });

  testWidgets('the keyboard alone: Tab shows the slider, arrows change it, '
      'Enter mutes', (tester) async {
    await open(tester);
    await container.read(volumeProvider.notifier).setLevel(.5);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await rest(tester);
    expect(slider, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(volume().level, .55);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(volume().level, .45);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(volume(), const Volume(.45, muted: true));
  });

  group('on the player the slider opens to the left of the button '
      '(decision 0178)', () {
    Future<void> openRow(WidgetTester tester, {double width = 340}) async {
      container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TranslationProvider(
            child: MaterialApp(
              theme: buildTheme(
                brightness: Brightness.dark,
                density: Density.pointer,
              ),
              home: Center(
                child: SizedBox(
                  width: width,
                  child: const VolumeRow(
                    leading: SizedBox(
                      key: Key('leading'),
                      width: 400,
                      height: 26,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('it never overlaps what is left of it, which never moves', (
      tester,
    ) async {
      for (final width in [228.0, 283.0, 340.0, 560.0]) {
        await openRow(tester, width: width);
        final leading = tester.getRect(find.byKey(const Key('leading')));
        final pointer = await mouse(tester);
        await pointer.moveTo(tester.getCenter(button));
        await rest(tester);
        await rest(tester);
        final box = tester.getRect(slider);
        final speaker = tester.getRect(button);
        expect(box.left, greaterThanOrEqualTo(leading.right + 8));
        expect(box.right, speaker.left - 8);
        expect(box.width, inInclusiveRange(56, 112));
        expect(box.center.dy, speaker.center.dy);
        expect(box.height, lessThanOrEqualTo(speaker.height));
        expect(tester.getRect(find.byKey(const Key('leading'))), leading);
        await pointer.moveTo(Offset.zero);
        await rest(tester);
        await rest(tester);
        expect(slider, findsNothing);
        await pointer.removePointer();
      }
    });

    testWidgets('only the button opens it, a slow walk to its far end keeps '
        'it, and dragging holds it', (tester) async {
      await openRow(tester);
      final pointer = await mouse(tester);
      final from = tester.getCenter(button);
      await pointer.moveTo(from.translate(-60, 0));
      await rest(tester);
      expect(slider, findsNothing);

      await pointer.moveTo(from);
      await rest(tester);
      await rest(tester);
      final box = tester.getRect(slider);
      for (var x = from.dx; x > box.left + 1; x -= 2) {
        await pointer.moveTo(Offset(x, from.dy));
        await tester.pump(const Duration(milliseconds: 40));
        expect(slider.hitTestable(), findsOneWidget);
      }
      await pointer.down(box.center);
      expect(volume().level, closeTo(.5, .02));
      await pointer.moveTo(box.center.translate(box.width / 4, -200));
      await rest(tester);
      expect(volume().level, closeTo(.75, .02));
      expect(slider, findsOneWidget);
      await pointer.up();
      await rest(tester);
      await rest(tester);
      expect(slider, findsNothing);
    });

    testWidgets('wheel over the slider, keyboard and mute work the same', (
      tester,
    ) async {
      await openRow(tester);
      await container.read(volumeProvider.notifier).setLevel(.5);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await rest(tester);
      expect(slider, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(volume().level, .55);
      final wheel = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(wheel.hover(tester.getCenter(slider)));
      await tester.sendEventToBinding(wheel.scroll(const Offset(0, 100)));
      expect(volume().level, .5);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(volume(), const Volume(.5, muted: true));
      await rest(tester);
    });

    for (final reduced in [false, true]) {
      testWidgets('it fades in${reduced ? ' without moving' : ' and slides'}', (
        tester,
      ) async {
        if (reduced) motion.reduceMotion(tester);
        await openRow(tester);
        final pointer = await mouse(tester);
        await pointer.moveTo(tester.getCenter(button));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        final fade = tester.widget<FadeTransition>(
          find
              .ancestor(of: slider, matching: find.byType(FadeTransition))
              .first,
        );
        expect(fade.opacity.value, inExclusiveRange(0, 1));
        final midway = tester.getRect(slider).left;
        await rest(tester);
        await rest(tester);
        final settled = tester.getRect(slider).left;
        expect(midway, reduced ? settled : greaterThan(settled));
      });
    }
  });
}
