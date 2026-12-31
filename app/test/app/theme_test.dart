import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:material_ui/material_ui.dart';

/// 主題的 token：顏色對到根目錄 `DESIGN.md` 第 2、6 節，其餘對到
/// `docs/design/DESIGN.md`〈字體、間距、圓角、動態〉。
void main() {
  ThemeData theme(Brightness brightness, {Density density = Density.touch}) =>
      buildTheme(brightness: brightness, density: density);

  group('dark colors', () {
    final colors = theme(Brightness.dark).extension<FmpColors>()!;

    test('match the neutral and functional tokens', () {
      expect(colors.bg, const Color(0xFF0D0D0D));
      expect(colors.cell, const Color(0xFF191A1A));
      expect(colors.label, const Color(0xFFF4F5F5));
      expect(colors.label2, const Color.fromRGBO(236, 239, 239, .66));
      expect(colors.sep, const Color.fromRGBO(255, 255, 255, .09));
      expect(colors.danger, const Color(0xFFFF7167));
      expect(colors.scrim, const Color.fromRGBO(0, 0, 0, .46));
      expect(colors.glassPress, const Color.fromRGBO(255, 255, 255, .15));
    });

    test('use a light fill with dark ink for main actions', () {
      expect(colors.accent, const Color(0xFFFFFFFF));
      expect(colors.accentFill, const Color(0xFFF4F5F5));
      expect(colors.accentInk, const Color(0xFF141616));
      expect(colors.accentSoft, const Color.fromRGBO(255, 255, 255, .16));
    });
  });

  group('light colors', () {
    final colors = theme(Brightness.light).extension<FmpColors>()!;

    test('match the neutral and functional tokens', () {
      expect(colors.bg, const Color(0xFFFFFFFF));
      expect(colors.group, const Color(0xFFF1F2F2));
      expect(colors.label, const Color(0xFF141616));
      expect(colors.label3, const Color.fromRGBO(20, 23, 23, .60));
      expect(colors.fill2, const Color.fromRGBO(20, 23, 23, .11));
      expect(colors.ok, const Color(0xFF148A4C));
      expect(colors.scrim, const Color.fromRGBO(18, 22, 22, .26));
      expect(colors.glassSolid, const Color(0xFFF6F7F7));
    });

    test('use ink for main actions', () {
      expect(colors.accent, const Color(0xFF141616));
      expect(colors.accentInk, const Color(0xFFFFFFFF));
    });
  });

  test('the Material theme follows the tokens', () {
    final dark = theme(Brightness.dark);
    expect(dark.brightness, Brightness.dark);
    expect(dark.scaffoldBackgroundColor, const Color(0xFF0D0D0D));
    expect(dark.colorScheme.onSurface, const Color(0xFFF4F5F5));
    final light = theme(Brightness.light);
    expect(light.brightness, Brightness.light);
    expect(light.colorScheme.primary, const Color(0xFF141616));
    expect(light.colorScheme.error, const Color(0xFFC22A1E));
  });

  group('text styles', () {
    test('use the phone column on touch', () {
      final text = theme(Brightness.dark).extension<FmpText>()!;
      _expectStyle(text.large, size: 34, line: 41, weight: FontWeight.w700);
      expect(text.large.letterSpacing, closeTo(-0.34, 1e-9));
      _expectStyle(text.head, size: 17, line: 22, weight: FontWeight.w600);
      _expectStyle(text.body, size: 17, line: 22, weight: FontWeight.w400);
      _expectStyle(text.cap2, size: 11, line: 13, weight: FontWeight.w400);
      expect(text.body.letterSpacing ?? 0, 0);
    });

    test('use the desktop column on pointer', () {
      final text = theme(
        Brightness.light,
        density: Density.pointer,
      ).extension<FmpText>()!;
      _expectStyle(text.large, size: 26, line: 32, weight: FontWeight.w700);
      _expectStyle(text.title1, size: 28, line: 34, weight: FontWeight.w700);
      _expectStyle(text.body, size: 14, line: 19, weight: FontWeight.w400);
      _expectStyle(text.cap, size: 11, line: 14, weight: FontWeight.w400);
    });

    test('numbers can use tabular figures', () {
      final text = theme(Brightness.dark).extension<FmpText>()!;
      expect(text.foot.tabular.fontFeatures, [
        const FontFeature.tabularFigures(),
      ]);
      expect(text.foot.tabular.fontSize, text.foot.fontSize);
    });

    test('body is the default text style', () {
      final textTheme = theme(Brightness.dark).textTheme;
      expect(textTheme.bodyMedium!.fontSize, 17);
      expect(textTheme.bodyMedium!.color, const Color(0xFFF4F5F5));
    });
  });

  group('metrics', () {
    test('use the phone values on touch', () {
      final metrics = theme(Brightness.dark).extension<FmpMetrics>()!;
      expect(metrics.minTarget, 44);
      expect(metrics.pagePadding, 16);
      expect(metrics.radii.group, 16);
      expect(metrics.radii.dialog, 26);
      expect(metrics.radii.coverCard, 12);
      expect(metrics.radii.field, 12);
    });

    test('use the desktop values on pointer', () {
      final metrics = theme(
        Brightness.dark,
        density: Density.pointer,
      ).extension<FmpMetrics>()!;
      expect(metrics.minTarget, 28);
      expect(metrics.pagePadding, 32);
      expect(metrics.radii.group, 12);
      expect(metrics.radii.menu, 14);
      expect(metrics.radii.capsule, 999);
      expect(metrics.radii.thumbnail, 6);
    });
  });

  test('spacing is the 4pt grid', () {
    expect(
      [
        FmpSpace.s1,
        FmpSpace.s2,
        FmpSpace.s3,
        FmpSpace.s4,
        FmpSpace.s5,
        FmpSpace.s6,
        FmpSpace.s8,
        FmpSpace.s10,
        FmpSpace.s14,
      ],
      [4, 8, 12, 16, 20, 24, 32, 40, 56],
    );
  });

  test('motion matches the design durations and curves', () {
    expect(FmpMotion.morph, const Duration(milliseconds: 520));
    expect(FmpMotion.morphCurve, const Cubic(.32, .72, 0, 1));
    expect(FmpMotion.springCurve, const Cubic(.32, 1.28, .52, 1));
    expect(FmpMotion.fast, const Duration(milliseconds: 160));
    expect(FmpMotion.mid, const Duration(milliseconds: 280));
    expect(FmpMotion.outCurve, const Cubic(.22, 1, .36, 1));
  });

  testWidgets('a screen reads the tokens from context', (tester) async {
    late FmpColors colors;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme(Brightness.light),
        home: Builder(
          builder: (context) {
            colors = context.fmpColors;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(colors.bg, const Color(0xFFFFFFFF));
  });

  // ISSUES 83：漢字、假名與英文由指定的字型畫，不讓系統照語言挑。
  testWidgets('text on Windows names its fonts, the Chinese one before the '
      'Korean one', (tester) async {
    for (final density in Density.values) {
      final style = await _shownStyle(
        tester,
        theme(Brightness.dark, density: density),
      );
      expect(style.fontFamily, 'Segoe UI Variable Text');
      expect(style.fontFamilyFallback, [
        'Segoe UI',
        'Microsoft YaHei UI',
        'Malgun Gothic',
      ]);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'text on the other platforms keeps the font of the system',
    (tester) async {
      final style = await _shownStyle(tester, theme(Brightness.dark));
      final untouched = await _shownStyle(tester, ThemeData());
      expect(style.fontFamily, untouched.fontFamily);
      expect(style.fontFamilyFallback, untouched.fontFamilyFallback);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}

/// 畫面上的一段字實際用的樣式。
Future<TextStyle> _shownStyle(WidgetTester tester, ThemeData theme) async {
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      theme: theme,
      home: const Material(
        child: Text('重試', style: TextStyle(fontWeight: FontWeight.w600)),
      ),
    ),
  );
  return tester.widget<RichText>(find.byType(RichText)).text.style!;
}

void _expectStyle(
  TextStyle style, {
  required double size,
  required double line,
  required FontWeight weight,
}) {
  expect(style.fontSize, size);
  expect(style.fontSize! * style.height!, closeTo(line, 1e-9));
  expect(style.fontWeight, weight);
}
