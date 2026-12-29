import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:material_ui/material_ui.dart';

/// 玻璃元件的三級、四種變體與「玻璃效果」切換（根目錄 `DESIGN.md` 第 6 節、
/// `docs/design/DESIGN.md`〈三級與平台〉）。級數從畫出來的東西認：折射級是 `LiquidGlassLens`，standard
/// 是 `LiquidGlassLite`，minimal 兩者都沒有、只有實心填色。
void main() {
  late ProviderContainer container;

  /// 測試不走 Impeller，預設當成能折射的裝置。
  ProviderContainer containerThat({required bool canRefract}) =>
      ProviderContainer(
        overrides: [glassCanRefractProvider.overrideWithValue(canRefract)],
      );

  setUp(() => container = containerThat(canRefract: true));
  tearDown(() => container.dispose());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Brightness brightness = Brightness.dark,
  }) => tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildTheme(brightness: brightness, density: Density.touch),
        themeAnimationDuration: Duration.zero,
        home: Center(child: child),
      ),
    ),
  );

  Widget glass({
    Key? key,
    GlassVariant variant = GlassVariant.regular,
    GlassTier? tier,
  }) => Glass(
    key: key,
    variant: variant,
    tier: tier,
    child: const SizedBox(width: 200, height: 56, child: Text('glass')),
  );

  Finder inGlass(Key key, Type type) =>
      find.descendant(of: find.byKey(key), matching: find.byType(type));

  /// 這個實例畫成哪一級。
  GlassTier tierOf(WidgetTester tester, Key key) {
    if (inGlass(key, LiquidGlassLens).evaluate().isNotEmpty) {
      return GlassTier.refract;
    }
    if (inGlass(key, LiquidGlassLite).evaluate().isNotEmpty) {
      return GlassTier.standard;
    }
    return GlassTier.minimal;
  }

  /// minimal 的實心填色。
  Color solidFillOf(WidgetTester tester, Key key) =>
      tester.widget<ColoredBox>(inGlass(key, ColoredBox).first).color;

  const a = Key('a');

  FmpColors colorsOf(Brightness brightness) => buildTheme(
    brightness: brightness,
    density: Density.touch,
  ).extension<FmpColors>()!;

  test('the glass effect starts at full (refract)', () {
    expect(container.read(glassEffectProvider), GlassTier.refract);
  });

  testWidgets('every glass follows the glass effect together', (tester) async {
    const keys = [Key('a'), Key('b'), Key('c')];
    await pump(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          glass(key: keys[0]),
          glass(key: keys[1], variant: GlassVariant.side),
          glass(key: keys[2]),
        ],
      ),
    );
    for (final tier in [
      GlassTier.refract,
      GlassTier.standard,
      GlassTier.minimal,
      GlassTier.refract,
    ]) {
      container.read(glassEffectProvider.notifier).set(tier);
      await tester.pump();
      expect([for (final k in keys) tierOf(tester, k)], [tier, tier, tier]);
    }
  });

  testWidgets('a device that cannot refract draws full glass as lite', (
    tester,
  ) async {
    container.dispose();
    container = containerThat(canRefract: false);
    await pump(
      tester,
      GlassStage(
        background: const SizedBox.expand(),
        child: Center(child: glass(key: a)),
      ),
    );
    expect(tierOf(tester, a), GlassTier.standard);
    expect(
      tester.widget<LiquidGlassLite>(inGlass(a, LiquidGlassLite)).blur,
      standardBlur,
    );
    // 設定裡選的沒有變。
    expect(container.read(glassEffectProvider), GlassTier.refract);
  });

  testWidgets('an instance can lower its own tier at runtime', (tester) async {
    await pump(tester, glass(key: a, tier: GlassTier.standard));
    expect(tierOf(tester, a), GlassTier.standard);

    await pump(tester, glass(key: a));
    expect(tierOf(tester, a), GlassTier.refract);
  });

  testWidgets('an instance never goes above the glass effect', (tester) async {
    container.read(glassEffectProvider.notifier).set(GlassTier.minimal);
    await pump(tester, glass(key: a, tier: GlassTier.refract));
    expect(tierOf(tester, a), GlassTier.minimal);
  });

  testWidgets('regular glass refracts with a 2.8 px blur', (tester) async {
    await pump(tester, glass(key: a));
    final style = tester
        .widget<LiquidGlassLens>(inGlass(a, LiquidGlassLens))
        .style;
    expect(style.liteGlass, isFalse);
    expect(style.blur, 2.8);
    expect(style.saturation, 2.3);
  });

  testWidgets('standard glass blurs by the lite blur value', (tester) async {
    container.read(glassEffectProvider.notifier).set(GlassTier.standard);
    await pump(tester, glass(key: a));
    expect(
      tester.widget<LiquidGlassLite>(inGlass(a, LiquidGlassLite)).blur,
      standardBlur,
    );
  });

  testWidgets('clear glass is a flat fill: the field under it is smooth', (
    tester,
  ) async {
    await pump(tester, glass(key: a, variant: GlassVariant.clear));
    expect(inGlass(a, LiquidGlassLens), findsNothing);
    expect(inGlass(a, LiquidGlassLite), findsNothing);
    expect(solidFillOf(tester, a).a, inExclusiveRange(0, 1));
  });

  testWidgets('glass with nothing under it paints the colour the glass would '
      'have, without blur or refraction', (tester) async {
    await pump(
      tester,
      const Glass(
        key: a,
        variant: GlassVariant.side,
        still: true,
        child: SizedBox(width: 100, height: 40),
      ),
    );
    expect(inGlass(a, LiquidGlassLens), findsNothing);
    expect(inGlass(a, LiquidGlassLite), findsNothing);
    expect(solidFillOf(tester, a).a, 1);
  });

  testWidgets('thick glass refracts with a 13 px blur', (tester) async {
    await pump(tester, glass(key: a, variant: GlassVariant.thick));
    final style = tester
        .widget<LiquidGlassLens>(inGlass(a, LiquidGlassLens))
        .style;
    expect((style.blur, style.saturation, style.dispersion), (13, 1.7, 1.2));
    expect(style.refractionWidth, 18);
    final n = style.refractionIndex;
    // 高 56 的提示與更高的選單都到上限：最外緣移 30。
    expect(70 * math.sqrt(1 - 1 / (n * n)), closeTo(30, .01));
  });

  // 包在 Opacity 裡的玻璃讀不到底下的畫面，淡完才跳出來。
  testWidgets('a fade reaches the glass itself instead of a layer around it', (
    tester,
  ) async {
    const fade = AlwaysStoppedAnimation(.4);
    for (final tier in GlassTier.values) {
      container.read(glassEffectProvider.notifier).set(tier);
      await pump(
        tester,
        GlassFade(
          opacity: fade,
          child: glass(key: a, variant: GlassVariant.thick),
        ),
      );
      expect(
        find.ancestor(
          of: find.byKey(a),
          matching: find.byWidgetPredicate(
            (w) => w is Opacity || (w is FadeTransition && w.opacity == fade),
          ),
        ),
        findsNothing,
      );
      final text = tester.widget<FadeTransition>(
        find
            .ancestor(
              of: find.text('glass'),
              matching: find.byType(FadeTransition),
            )
            .first,
      );
      expect(text.opacity.value, .4);
      switch (tier) {
        case GlassTier.refract:
          expect(
            tester.widget<LiquidGlassLens>(inGlass(a, LiquidGlassLens)).opacity,
            .4,
          );
        case GlassTier.standard:
          expect(
            tester.widget<LiquidGlassLite>(inGlass(a, LiquidGlassLite)).blur,
            closeTo(28 * .4, .01),
          );
        case GlassTier.minimal:
          expect(solidFillOf(tester, a).a, closeTo(.4, .01));
      }
    }
  });

  testWidgets('the edge of a 64 px capsule moves the backdrop by 32 px', (
    tester,
  ) async {
    await pump(
      tester,
      const Glass(key: a, child: SizedBox(width: 400, height: 64)),
    );
    final style = tester
        .widget<LiquidGlassLens>(inGlass(a, LiquidGlassLens))
        .style;
    // 套件在最外緣移 70 × √(1 − 1/n²)。
    final n = style.refractionIndex;
    expect(70 * math.sqrt(1 - 1 / (n * n)), closeTo(32, .01));
    expect(style.refractionWidth, 24);
  });

  testWidgets('thick glass stays 28 px thick at standard', (tester) async {
    container.read(glassEffectProvider.notifier).set(GlassTier.standard);
    await pump(tester, glass(key: a, variant: GlassVariant.thick));
    expect(
      tester.widget<LiquidGlassLite>(inGlass(a, LiquidGlassLite)).blur,
      28,
    );
  });

  testWidgets('minimal thick glass is the solid glass colour', (tester) async {
    container.read(glassEffectProvider.notifier).set(GlassTier.minimal);
    await pump(tester, glass(key: a, variant: GlassVariant.thick));
    expect(inGlass(a, BackdropFilter), findsNothing);
    expect(solidFillOf(tester, a), colorsOf(Brightness.dark).glassSolid);
  });

  testWidgets('minimal glass is the solid glass colour', (tester) async {
    container.read(glassEffectProvider.notifier).set(GlassTier.minimal);
    await pump(tester, glass(key: a));
    expect(inGlass(a, BackdropFilter), findsNothing);
    expect(solidFillOf(tester, a), colorsOf(Brightness.dark).glassSolid);

    await pump(tester, glass(key: a), brightness: Brightness.light);
    expect(solidFillOf(tester, a), colorsOf(Brightness.light).glassSolid);
  });

  testWidgets('minimal clear glass is the solid colour of the theme', (
    tester,
  ) async {
    container.read(glassEffectProvider.notifier).set(GlassTier.minimal);
    for (final brightness in Brightness.values) {
      await pump(
        tester,
        glass(key: a, variant: GlassVariant.clear),
        brightness: brightness,
      );
      await tester.pumpAndSettle();
      expect(solidFillOf(tester, a), colorsOf(brightness).glassSolid);
    }
  });

  // 拖視窗、滑鼠移上去都會讓玻璃重建。填色跟著底下的亮度走時，套件在重建時
  // 把它清掉、下次讀到亮度才補回來，看起來就是一閃（決定 0144：深色固定填色）。
  testWidgets('dark glass keeps its tint when it is resized', (tester) async {
    final shot = GlobalKey();
    // 中間亮度：全白全黑時清掉前後剛好是同一個顏色。
    final below = ValueNotifier(const Color(0xFF707070));
    addTearDown(below.dispose);
    Future<void> show(double width) => pump(
      tester,
      RepaintBoundary(
        key: shot,
        child: GlassStage(
          background: ValueListenableBuilder(
            valueListenable: below,
            builder: (_, color, _) => ColoredBox(color: color),
          ),
          child: Center(
            child: Glass(child: SizedBox(width: width, height: 56)),
          ),
        ),
      ),
    );
    // 讓套件有時間讀底下的亮度。
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pump();
    }

    /// 玻璃正中間剛畫好的那一格。
    Future<int> tint() async => (await tester.runAsync(() async {
      final box = shot.currentContext!.findRenderObject()!;
      final layer = box.debugLayer! as OffsetLayer;
      final image = await layer.toImage(box.paintBounds);
      final bytes = (await image.toByteData())!;
      final at = (image.height ~/ 2) * image.width + image.width ~/ 2;
      image.dispose();
      return bytes.getUint8(at * 4);
    }))!;

    await show(400);
    await settle();
    // 底下的內容一直在動一點點。
    for (final color in const [Color(0xFF747474), Color(0xFF717171)]) {
      below.value = color;
      await settle();
    }
    final settled = await tint();

    await show(401);
    expect(await tint(), settled);
  });

  testWidgets('text on clear glass follows the theme', (tester) async {
    for (final brightness in Brightness.values) {
      await pump(
        tester,
        glass(key: a, variant: GlassVariant.clear),
        brightness: brightness,
      );
      await tester.pumpAndSettle();
      final text = tester.widget<DefaultTextStyle>(
        find
            .ancestor(
              of: find.text('glass'),
              matching: find.byType(DefaultTextStyle),
            )
            .first,
      );
      expect(text.style.color, colorsOf(brightness).glassInk);
    }
  });

  testWidgets('text on regular glass uses the glass ink', (tester) async {
    await pump(tester, glass(key: a), brightness: Brightness.light);
    final text = tester.widget<DefaultTextStyle>(
      find
          .ancestor(
            of: find.text('glass'),
            matching: find.byType(DefaultTextStyle),
          )
          .first,
    );
    expect(text.style.color, colorsOf(Brightness.light).glassInk);
  });
}
