import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/confirm_dialog.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/toast/toast.dart';
import 'package:fmp/ui/toast/toast_layer.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:material_ui/material_ui.dart';

/// 選單從按下的地方長出來、縮回去，以及選單、確認框、提示共用的厚玻璃
/// （根目錄 `DESIGN.md` 第 6、8 節）。
void main() {
  // 滑鼠密度；視窗窄於 600 時照手機。
  void testMac(String name, WidgetTesterCallback body) => testWidgets(
    name,
    body,
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  late BuildContext page;
  late ProviderContainer container;

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
    Brightness brightness = Brightness.dark,
    bool reduced = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (reduced) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }
    container = ProviderContainer(
      overrides: [glassCanRefractProvider.overrideWithValue(true)],
    );
    addTearDown(container.dispose);
    // 同一個測試裡再開一次時從頭來。
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildTheme(
              brightness: brightness,
              density: Density.ofWindow(size.width),
            ),
            home: const Text('first page'),
          ),
        ),
      ),
    );
    // 底下還有一頁：關太多次時看得出來。
    Navigator.of(tester.element(find.text('first page'))).push(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        pageBuilder: (context, _, _) {
          page = context;
          return Material(
            child: Stack(
              children: [
                const Text('second page'),
                Positioned.fill(
                  child: ToastLayer(
                    bottom: 24,
                    stretch: false,
                    touch: size.width < 600,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  const press = Offset(400, 300);

  Future<int?> open({Offset at = press}) => showGlassMenu<int>(
    context: page,
    at: at,
    entries: const [
      GlassMenuItem(value: 1, label: 'One', icon: FmpIcons.play, shortcut: 'K'),
      GlassMenuItem(value: 2, label: 'Two'),
    ],
  );

  final grow = find.byKey(const Key('menu-grow'));
  final menu = find.ancestor(
    of: find.text('One'),
    matching: find.byType(Glass),
  );

  /// 選單畫在螢幕上的框（算進縮放）。
  Rect drawn(WidgetTester tester) {
    final box = tester.renderObject<RenderBox>(menu);
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  double shown(WidgetTester tester) => tester
      .widget<GlassFade>(
        find.ancestor(of: menu, matching: find.byType(GlassFade)),
      )
      .opacity
      .value;

  Future<void> frame(WidgetTester tester, [int ms = 0]) =>
      tester.pump(Duration(milliseconds: ms));

  testMac('a menu grows out of where it was opened and shrinks back', (
    tester,
  ) async {
    await start(tester);
    final result = open();
    await frame(tester);
    await frame(tester, 30);
    final early = drawn(tester);
    expect(early.topLeft, offsetMoreOrLessEquals(press, epsilon: .01));
    expect(early.width, inExclusiveRange(236 * .2, 236));
    expect(shown(tester), inExclusiveRange(0, 1));

    await tester.pumpAndSettle();
    expect(drawn(tester).topLeft, press);
    expect(drawn(tester).width, moreOrLessEquals(236, epsilon: .01));
    expect(shown(tester), 1);

    await tester.tapAt(const Offset(20, 700));
    await frame(tester);
    await frame(tester, 60);
    final closing = drawn(tester);
    expect(closing.topLeft, offsetMoreOrLessEquals(press, epsilon: .01));
    expect(closing.width, lessThan(236));
    await tester.pumpAndSettle();
    expect(grow, findsNothing);
    expect(await result, isNull);
  });

  testMac('a menu that flips at the corner still grows from the press', (
    tester,
  ) async {
    await start(tester);
    const corner = Offset(1270, 790);
    open(at: corner);
    await frame(tester);
    await frame(tester, 30);
    expect(
      drawn(tester).bottomRight,
      offsetMoreOrLessEquals(corner, epsilon: .01),
    );
    await tester.pumpAndSettle();
    expect(drawn(tester).bottomRight, corner);
  });

  testMac('with reduced motion a menu is there at once and gone at once', (
    tester,
  ) async {
    await start(tester, reduced: true);
    open();
    await frame(tester);
    await frame(tester);
    expect(drawn(tester).width, 236);
    expect(shown(tester), 1);
    await tester.tapAt(const Offset(20, 700));
    await frame(tester);
    await frame(tester);
    expect(grow, findsNothing);
  });

  testMac('closing halfway through opening goes back without a jump', (
    tester,
  ) async {
    await start(tester);
    open();
    await frame(tester);
    await frame(tester, 60);
    final before = drawn(tester).width;
    await tester.tapAt(const Offset(20, 700));
    await frame(tester);
    expect(drawn(tester).width, moreOrLessEquals(before, epsilon: 1));
    await frame(tester, 16);
    expect(drawn(tester).width, lessThan(before));
    await tester.pumpAndSettle();
    expect(grow, findsNothing);
    expect(find.text('second page'), findsOneWidget);
  });

  testMac('tapping an item twice closes only the menu', (tester) async {
    await start(tester);
    final result = open();
    await tester.pumpAndSettle();
    final at = tester.getCenter(find.text('Two'));
    // 同一格畫面裡的兩下。
    await tester.tapAt(at);
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(await result, 2);
    expect(find.text('second page'), findsOneWidget);
  });

  testMac('opening and closing quickly while a toast appears leaves '
      'nothing behind', (tester) async {
    await start(tester);
    for (var i = 0; i < 6; i++) {
      open(at: press + Offset(i * 10, 0));
      await frame(tester);
      await frame(tester, 40);
      container.read(toastProvider.notifier).show(ToastMessage('toast $i'));
      await tester.tapAt(const Offset(20, 700));
      await frame(tester, 30);
    }
    await tester.pumpAndSettle();
    expect(grow, findsNothing);
    expect(find.text('toast 5'), findsOneWidget);
    expect(find.byType(Glass), findsOneWidget);
    await tester.pump(Toasts.plainDuration);
    await tester.pumpAndSettle();
    expect(find.byType(Glass), findsNothing);
    expect(find.text('second page'), findsOneWidget);
  });

  testMac('a toast fades its own glass in and out', (tester) async {
    await start(tester);
    container.read(toastProvider.notifier).show(const ToastMessage('copied'));
    await frame(tester);
    await frame(tester, 60);
    double lens() =>
        tester.widget<LiquidGlassLens>(find.byType(LiquidGlassLens)).opacity;
    expect(lens(), inExclusiveRange(0, 1));
    await tester.pump(const Duration(seconds: 1));
    expect(lens(), 1);
    container.read(toastProvider.notifier).dismiss();
    await frame(tester);
    await frame(tester, 60);
    expect(lens(), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(find.byType(LiquidGlassLens), findsNothing);
  });

  for (final (name, size) in [
    ('desktop', const Size(1280, 800)),
    ('phone', const Size(390, 844)),
  ]) {
    testMac('the lit row fades in and lets the glass through ($name)', (
      tester,
    ) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      for (final brightness in Brightness.values) {
        await start(tester, size: size, brightness: brightness);
        open(at: const Offset(20, 100));
        await tester.pumpAndSettle();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(find.text('One')));

        double lit() {
          for (final box in tester.widgetList<DecoratedBox>(
            find.ancestor(
              of: find.text('One'),
              matching: find.byType(DecoratedBox),
            ),
          )) {
            if (box.decoration case BoxDecoration(
              :final color?,
              borderRadius: BorderRadius(),
            )) {
              return color.a;
            }
          }
          return 0;
        }

        final full = FmpColors.of(brightness).glassPress.a;
        await frame(tester);
        await frame(tester, 30);
        expect(lit(), inExclusiveRange(0, full));
        await tester.pumpAndSettle();
        expect(lit(), full);
        expect(
          tester.widget<Text>(find.text('One')).style!.color,
          FmpColors.of(brightness).glassInk,
        );
        await mouse.removePointer();
      }
    });
  }

  testMac('a destructive item is red in its icon only', (tester) async {
    await start(tester);
    showGlassMenu<int>(
      context: page,
      at: press,
      entries: const [
        GlassMenuItem(
          value: 1,
          label: 'Remove',
          icon: FmpIcons.trash,
          destructive: true,
        ),
      ],
    ).ignore();
    await tester.pumpAndSettle();
    final colors = FmpColors.of(Brightness.dark);
    expect(
      tester.widget<Text>(find.text('Remove')).style!.color,
      colors.glassInk,
    );
    expect(tester.widget<FmpIcon>(find.byType(FmpIcon)).color, colors.danger);
  });

  // 折射與模糊過後，全白與全黑的封面還是全白與全黑：最壞的情況。
  for (final under in const [Color(0xFFFFFFFF), Color(0xFF000000)]) {
    testMac('text on the glass over $under has a contrast of 4.5', (
      tester,
    ) async {
      for (final brightness in Brightness.values) {
        await start(tester, brightness: brightness);
        container
            .read(toastProvider.notifier)
            .show(ToastMessage('toast', action: ToastAction('Retry', () {})));
        await tester.pumpAndSettle();
        final fill = tester
            .widget<LiquidGlassLens>(find.byType(LiquidGlassLens))
            .style
            .color;
        container.read(toastProvider.notifier).dismiss();
        await tester.pumpAndSettle();

        final colors = FmpColors.of(brightness);
        final glass = Color.alphaBlend(fill, under);
        final lit = Color.alphaBlend(colors.glassPress, glass);
        final button = Color.alphaBlend(colors.accentSoft, glass);
        for (final (name, ink, on) in [
          ('text', colors.glassInk, glass),
          ('secondary text', colors.glassInk2, glass),
          ('the lit row', colors.glassInk, lit),
          ('the toast button', colors.accent, button),
          ('the destructive button', colors.accentInk, colors.danger),
        ]) {
          expect(
            _contrast(ink, on),
            greaterThanOrEqualTo(4.5),
            reason: '$name, $brightness',
          );
        }
      }
    });
  }

  testMac('the glass effect setting reaches menus, dialogs and toasts', (
    tester,
  ) async {
    await start(tester);
    container
        .read(toastProvider.notifier)
        .show(ToastMessage('toast', action: ToastAction('Retry', () {})));
    showConfirmDialog(
      page,
      title: 'Clear?',
      message: 'All of it',
      cancelLabel: 'Cancel',
      confirmLabel: 'Clear',
    ).ignore();
    open().ignore();
    await tester.pumpAndSettle();
    expect(find.byType(Glass), findsNWidgets(3));
    for (final (tier, lens, lite) in [
      (GlassTier.refract, 3, null),
      (GlassTier.standard, 0, 3),
      (GlassTier.minimal, 0, 0),
    ]) {
      container.read(glassEffectProvider.notifier).set(tier);
      await tester.pump();
      expect(find.byType(LiquidGlassLens), findsNWidgets(lens));
      // 測試不走 Impeller，折射的那種自己退成輕量的。
      if (lite != null) {
        expect(find.byType(LiquidGlassLite), findsNWidgets(lite));
      }
    }
    container.read(toastProvider.notifier).dismiss();
    await tester.pumpAndSettle();
  });
}

/// WCAG 的對比；[ink] 半透明時先疊在 [on] 上。
double _contrast(Color ink, Color on) {
  final a = Color.alphaBlend(ink, on).computeLuminance();
  final b = on.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}
