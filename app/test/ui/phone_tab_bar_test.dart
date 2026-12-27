import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/glass/glass_pill.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/phone_tab_bar.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:material_ui/material_ui.dart';

import '../support/motion.dart';

/// 手機的導覽可以按住拖（票 070）：放開才換頁、只換一次；被系統收走就回到
/// 原位；三級玻璃與減少動態效果都能拖。
void main() {
  const width = 290.0;
  const slot = (width - 8) / 3;

  setUp(() => LocaleSettings.setLocaleSync(AppLocale.zhTw));
  tearDown(
    () => LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale),
  );

  /// 導覽放在 (50, 400)，回傳每次要求換到哪一項。
  Future<List<Destination>> pump(
    WidgetTester tester, {
    GlassTier tier = GlassTier.refract,
    Destination start = Destination.home,
  }) async {
    final asked = <Destination>[];
    var current = start;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [drawnGlassTierProvider.overrideWithValue(tier)],
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildTheme(
              brightness: Brightness.dark,
              density: Density.touch,
            ),
            home: Scaffold(
              body: GlassStage(
                background: const SizedBox.expand(),
                child: Stack(
                  children: [
                    Positioned(
                      left: 50,
                      top: 400,
                      width: width,
                      height: 62,
                      child: StatefulBuilder(
                        builder: (context, setState) => PhoneTabBar(
                          width: width,
                          current: current,
                          onTab: (d) {
                            asked.add(d);
                            setState(() => current = d);
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return asked;
  }

  /// 第 [tab] 項的正中，螢幕座標。
  Offset at(double tab) => Offset(50 + 4 + slot * (tab + .5), 431);

  /// 玻璃膠囊的中心在第幾項；沒有拿起時是 null。
  double? glassAt(WidgetTester tester) {
    final pill = find.byType(GlassPill);
    if (pill.evaluate().isEmpty) return null;
    final center = tester.widget<GlassPill>(pill).center;
    return (center.dx - 4) / slot - .5;
  }

  double flatAt(WidgetTester tester) =>
      (tester.getCenter(find.byKey(const Key('tab-indicator'))).dx - 54) /
          slot -
      .5;

  Future<void> frames(WidgetTester tester, int count) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// 按在 [from]、分段移到 [to]，還沒放開。
  Future<TestGesture> drag(
    WidgetTester tester,
    double from,
    double to, {
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    final gesture = await tester.startGesture(at(from), kind: kind);
    for (var i = 1; i <= 20; i++) {
      await gesture.moveTo(Offset.lerp(at(from), at(to), i / 20)!);
      await frames(tester, 1);
    }
    return gesture;
  }

  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
    testWidgets('a ${kind.name} drag lifts the glass under the finger and '
        'switches once, on release', (tester) async {
      final asked = await pump(tester);
      expect(glassAt(tester), isNull);

      final gesture = await drag(tester, 0, 1.8, kind: kind);
      await frames(tester, 40);
      expect(glassAt(tester), closeTo(1.8, .02));
      expect(asked, isEmpty, reason: 'passing 音樂庫 must not open it');

      await gesture.up();
      expect(asked, [Destination.settings]);
      await tester.pumpAndSettle();
      expect(asked, [Destination.settings]);
      expect(glassAt(tester), isNull);
      expect(flatAt(tester), closeTo(2, .001));
    });
  }

  testWidgets('the glass keeps up while the finger keeps moving', (
    tester,
  ) async {
    await pump(tester);
    final gesture = await tester.startGesture(at(0));
    await frames(tester, 30);
    // 每一格都移動，兩秒走兩項：膠囊不能等手指停下才追上。
    for (var i = 1; i <= 120; i++) {
      await gesture.moveTo(at(2 * i / 120));
      await frames(tester, 1);
      expect(glassAt(tester), closeTo(2 * i / 120, .1));
    }
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('the glass is bigger than the flat pill while it is held', (
    tester,
  ) async {
    await pump(tester);
    final gesture = await drag(tester, 0, 1);
    await frames(tester, 60);
    final pill = tester.widget<GlassPill>(find.byType(GlassPill));
    expect(pill.liftedSize.width, greaterThan(pill.restSize.width));
    expect(pill.liftedSize.height, greaterThan(pill.restSize.height));
    expect(pill.maxStretch, greaterThan(0));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('the glass reads the bar beneath it, not the copy the other '
      'glass shares', (tester) async {
    await pump(tester);
    final gesture = await drag(tester, 0, 1);
    final batch = tester.widget<LiquidGlassBatch>(
      find
          .ancestor(
            of: find.descendant(
              of: find.byType(GlassPill),
              matching: find.byType(LiquidGlassLens),
            ),
            matching: find.byType(LiquidGlassBatch),
          )
          .first,
    );
    expect(batch.enabled, isFalse);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('holding another tab brings the pill there, moving on takes it '
      'along', (tester) async {
    final asked = await pump(tester);
    final gesture = await tester.startGesture(at(2));
    await frames(tester, 6);
    expect(glassAt(tester), isNull, reason: 'still a tap');
    await frames(tester, 60);
    expect(glassAt(tester), closeTo(2, .02));
    await gesture.moveTo(at(1.2));
    await frames(tester, 60);
    expect(glassAt(tester), closeTo(1.2, .02));
    expect(asked, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(asked, [Destination.library]);
  });

  testWidgets('dragging past either end stops at the first and last tab', (
    tester,
  ) async {
    final asked = await pump(tester, start: Destination.library);
    var gesture = await drag(tester, 1, 6);
    await frames(tester, 60);
    expect(glassAt(tester), closeTo(2, .01));
    await gesture.up();
    await tester.pumpAndSettle();
    gesture = await drag(tester, 2, -4);
    await frames(tester, 60);
    expect(glassAt(tester), closeTo(0, .01));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(asked, [Destination.settings, Destination.home]);
  });

  for (final hold in [false, true]) {
    testWidgets('when the system takes the gesture away the pill goes back '
        '(${hold ? 'held' : 'dragged'})', (tester) async {
      final asked = await pump(tester);
      final TestGesture gesture;
      if (hold) {
        gesture = await tester.startGesture(at(0));
        await frames(tester, 20);
        await gesture.moveTo(at(2));
      } else {
        gesture = await drag(tester, 0, 2);
      }
      await frames(tester, 40);
      expect(glassAt(tester), closeTo(2, .02));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(asked, isEmpty);
      expect(glassAt(tester), isNull);
      expect(flatAt(tester), closeTo(0, .001));
    });
  }

  testWidgets('a tap switches with the flat pill, without any glass', (
    tester,
  ) async {
    final asked = await pump(tester);
    await tester.tapAt(at(1));
    for (var i = 0; i < 60; i++) {
      await frames(tester, 1);
      expect(glassAt(tester), isNull);
    }
    expect(asked, [Destination.library]);
    expect(flatAt(tester), closeTo(1, .001));
  });

  testWidgets('a vertical swipe over the bar does nothing', (tester) async {
    final asked = await pump(tester);
    final gesture = await tester.startGesture(at(1));
    for (var i = 1; i <= 10; i++) {
      await gesture.moveBy(const Offset(0, -12));
      await frames(tester, 1);
      expect(glassAt(tester), isNull);
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
  });

  testWidgets('a swipe up that drifts sideways is still not a drag', (
    tester,
  ) async {
    final asked = await pump(tester);
    // 斜著：點擊先放棄，只剩拖動一個，也不能因此自動開始。
    final gesture = await tester.startGesture(at(1));
    await gesture.moveBy(const Offset(14, -15));
    await frames(tester, 1);
    expect(glassAt(tester), isNull);
    await gesture.moveBy(const Offset(2, -40));
    await frames(tester, 30);
    expect(glassAt(tester), isNull);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
  });

  testWidgets('a second finger does not disturb the drag', (tester) async {
    final asked = await pump(tester);
    final gesture = await drag(tester, 0, 2);
    await tester.tapAt(at(1), pointer: 9);
    await frames(tester, 40);
    expect(asked, isEmpty);
    expect(glassAt(tester), closeTo(2, .02));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(asked, [Destination.settings]);
  });

  for (final tier in [GlassTier.standard, GlassTier.minimal]) {
    testWidgets('with glass ${tier.name} the flat pill follows the finger and '
        'nothing refracts', (tester) async {
      final asked = await pump(tester, tier: tier);
      final gesture = await drag(tester, 0, 1.7);
      await frames(tester, 40);
      expect(glassAt(tester), isNull);
      expect(flatAt(tester), closeTo(1.7, .02));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(asked, [Destination.settings]);
      expect(flatAt(tester), closeTo(2, .001));
    });
  }

  for (final tier in GlassTier.values) {
    testWidgets('with reduced motion and glass ${tier.name} the pill keeps its '
        'size and lands at once', (tester) async {
      reduceMotion(tester);
      final asked = await pump(tester, tier: tier);
      final gesture = await drag(tester, 0, 1.7);
      if (tier == GlassTier.refract) {
        final pill = tester.widget<GlassPill>(find.byType(GlassPill));
        expect(glassAt(tester), closeTo(1.7, .001));
        expect(pill.liftedSize, pill.restSize);
        expect(pill.maxStretch, 0);
      } else {
        expect(flatAt(tester), closeTo(1.7, .001));
        expect(
          tester.getSize(find.byKey(const Key('tab-indicator'))).width,
          closeTo(slot, .001),
        );
      }
      await gesture.up();
      await tester.pump();
      expect(asked, [Destination.settings]);
      expect(glassAt(tester), isNull);
      final landed = find.byKey(const Key('tab-indicator-settings'));
      expect(
        tester
            .widget<FadeTransition>(
              find
                  .ancestor(of: landed, matching: find.byType(FadeTransition))
                  .first,
            )
            .opacity
            .value,
        1,
      );
      await tester.pumpAndSettle();
    });
  }

  testWidgets('the keyboard still walks one tab at a time and Enter opens it', (
    tester,
  ) async {
    final asked = await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(asked, [Destination.library]);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(asked, [Destination.library, Destination.settings]);
  });

  testWidgets('screen readers still get one named button per tab, and no '
      'dragging', (tester) async {
    final handle = tester.ensureSemantics();
    final asked = await pump(tester);
    for (final (label, selected) in [
      ('首頁', true),
      ('音樂庫', false),
      ('設定', false),
    ]) {
      final data = tester.getSemantics(find.text(label)).getSemanticsData();
      expect(data.label, label);
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.flagsCollection.isSelected.toBoolOrNull(), selected);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.hasAction(SemanticsAction.longPress), isFalse);
      expect(data.hasAction(SemanticsAction.scrollLeft), isFalse);
    }
    tester.semantics.tap(find.semantics.byLabel('設定'));
    await tester.pumpAndSettle();
    expect(asked, [Destination.settings]);
    handle.dispose();
  });
}
