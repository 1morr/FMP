import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/player/ambient_colors.dart';
import 'package:fmp/ui/player/player_background.dart';

/// 播放頁背景從封面取的顏色（根目錄 `DESIGN.md` 5.2）：取最常見的四個，移開
/// 紫色、藍和紅不疊在一起、夾住明度與彩度；取不到時是中性灰。
void main() {
  /// [count] 個 RGBA 像素，第 i 個的顏色由 [color] 給。
  Uint8List pixels(int count, List<int> Function(int i) color) {
    final out = Uint8List(count * 4);
    for (var i = 0; i < count; i++) {
      final c = color(i);
      out.setRange(i * 4, i * 4 + 4, c);
    }
    return out;
  }

  /// 兩個顏色的各色版差不超過 [tolerance]。
  Matcher near(Color expected, [int tolerance = 8]) => predicate<Color>((c) {
    int ch(double v) => (v * 255).round();
    return (ch(c.r) - ch(expected.r)).abs() <= tolerance &&
        (ch(c.g) - ch(expected.g)).abs() <= tolerance &&
        (ch(c.b) - ch(expected.b)).abs() <= tolerance;
  }, 'is within $tolerance of $expected');

  List<Oklch> cover(List<int> colors) => [
    for (final color in colors) Oklch.fromColor(Color(0xFF000000 | color)),
  ];

  /// 票列的封面顏色，加上容易混出紫色的幾種。
  final covers = {
    'purple': cover([0x7C3AED, 0x5B21B6, 0xD8B4FE, 0x3B0764]),
    'indigo': cover([0x4338CA, 0x1E1B4B, 0xA5B4FC, 0x312E81]),
    'magenta': cover([0xC026D3, 0xF0ABFC, 0x701A75, 0x86198F]),
    'red on blue': cover([0x14243C, 0xC83A30, 0xFFE0A0, 0x0A0F1A]),
    'blue on red': cover([0xD62828, 0x1D4ED8, 0xF2F2F2, 0x111111]),
    'red and blue on white': cover([0xFFFFFF, 0xD62828, 0x1D4ED8, 0xF72585]),
    'red and blue on yellow': cover([0xFFDD00, 0x1D4ED8, 0xD62828, 0xEC4899]),
    'black': cover([0x000000, 0x000000, 0x000000, 0x000000]),
    'white': cover([0xFFFFFF, 0xFFFFFF, 0xFFFFFF, 0xFFFFFF]),
    'yellow': cover([0xFFDD00, 0xFFF59D, 0xFAB005, 0xFFDD00]),
  };

  test('Oklch matches the reference values and converts back', () {
    // https://bottosson.github.io/posts/oklab/ 與 CSS Color 4 的 sRGB 藍。
    final blue = Oklch.fromColor(const Color(0xFF0000FF));
    expect(blue.l, closeTo(.452, .001));
    expect(blue.c, closeTo(.313, .001));
    expect(blue.h, closeTo(264.05, .1));
    for (final color in const [
      Color(0xFF7C3AED),
      Color(0xFFFFDD00),
      Color(0xFF123456),
      Color(0xFFFFFFFF),
      Color(0xFF000000),
    ]) {
      expect(Oklch.fromColor(color).toColor(), near(color, 1));
    }
  });

  group('AmbientColors.of', () {
    for (final brightness in Brightness.values) {
      for (final MapEntry(key: name, value: colors) in covers.entries) {
        test('$name, ${brightness.name}: no purple, inside the bands', () {
          final field = AmbientColors.of(colors, brightness);
          final (from, to, chroma) = brightness == Brightness.dark
              ? (.22, .40, .074)
              : (.86, .96, .042);
          for (final color in [field.base, ...field.blobs]) {
            final c = Oklch.fromColor(color);
            expect(c.l, inInclusiveRange(from - .005, to + .005));
            expect(c.c, lessThanOrEqualTo(chroma + .002));
            if (c.c > .01) {
              expect(c.h, isNot(inExclusiveRange(266.5, 344.5)));
            }
          }
        });
      }
    }

    test('a purple cover becomes blue, red on blue becomes amber', () {
      final purple = AmbientColors.of(covers['purple']!, Brightness.dark);
      expect(Oklch.fromColor(purple.base).h, closeTo(252, 2));
      final bus = AmbientColors.of(covers['red on blue']!, Brightness.dark);
      expect(Oklch.fromColor(bus.blobs.first).h, closeTo(66, 2));
    });

    test('blue on a red cover loses its colour instead', () {
      final field = AmbientColors.of(covers['blue on red']!, Brightness.dark);
      expect(Oklch.fromColor(field.base).c, greaterThan(.05));
      expect(Oklch.fromColor(field.blobs.first).c, lessThan(.005));
    });
  });

  /// 色團疊在一起之後才是看得到的顏色：畫出來逐個像素看。
  testWidgets('no drawn pixel is purple, for any cover in either theme', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final purple = <String>[];
    for (final brightness in Brightness.values) {
      for (final MapEntry(key: name, value: colors) in covers.entries) {
        await tester.pumpWidget(
          PlayerBackground(
            key: ValueKey('$name $brightness'),
            colors: AmbientColors.of(colors, brightness),
          ),
        );
        final data = await _drawn(tester);
        var count = 0;
        for (var i = 0; i < data.lengthInBytes; i += 4) {
          final c = Oklch.fromColor(
            Color.fromARGB(
              255,
              data.getUint8(i),
              data.getUint8(i + 1),
              data.getUint8(i + 2),
            ),
          );
          if (c.c > .015 && c.h > 275 && c.h < 345) count++;
        }
        if (count > 0) purple.add('$name ${brightness.name}: $count px');
      }
    }
    expect(purple, isEmpty);
  });

  group('PlayerBackground', () {
    Widget background(List<Oklch> colors, {bool reduced = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: PlayerBackground(
        colors: AmbientColors.of(colors, Brightness.dark),
      ),
    );

    /// 左上角沒有色團，看到的就是底色。
    Future<Color> corner(WidgetTester tester) async {
      final data = await _drawn(tester);
      return Color.fromARGB(
        255,
        data.getUint8(0),
        data.getUint8(1),
        data.getUint8(2),
      );
    }

    for (final reduced in [false, true]) {
      testWidgets('a new cover fades the colours over, reduced: $reduced', (
        tester,
      ) async {
        await tester.pumpWidget(
          background(covers['yellow']!, reduced: reduced),
        );
        final from = await corner(tester);
        await tester.pumpWidget(
          background(covers['purple']!, reduced: reduced),
        );
        await tester.pump(const Duration(milliseconds: 60));
        final midway = await corner(tester);
        await tester.pump(const Duration(seconds: 1));
        final to = await corner(tester);
        expect(midway.b, inExclusiveRange(from.b, to.b));
        expect(
          to,
          near(AmbientColors.of(covers['purple']!, Brightness.dark).base, 1),
        );
      });
    }

    for (final reduced in [false, true]) {
      testWidgets('the blobs ${reduced ? 'stay' : 'drift'}, '
          'reduced: $reduced', (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          background(covers['red on blue']!, reduced: reduced),
        );
        await tester.pump();
        final before = (await _drawn(tester)).buffer.asUint8List();
        await tester.pump(const Duration(seconds: 14));
        await tester.pump(const Duration(milliseconds: 16));
        final after = (await _drawn(tester)).buffer.asUint8List();
        expect(after, reduced ? equals(before) : isNot(equals(before)));
      });
    }
  });

  group('coverColorsFromRgba', () {
    const red = [200, 40, 40, 255];
    const nearRed = [190, 50, 50, 255];
    const blue = [40, 40, 200, 255];
    const green = [40, 200, 40, 255];
    const white = [240, 240, 240, 255];

    test('the four most common distinct colours, most common first', () {
      // 近似紅比藍多，但和紅算同一個顏色。
      final colors = coverColorsFromRgba(
        pixels(100, (i) {
          if (i < 40) return red;
          if (i < 65) return nearRed;
          if (i < 85) return blue;
          if (i < 95) return green;
          return white;
        }),
      ).map((c) => c.toColor()).toList();
      expect(colors, hasLength(4));
      expect(colors[0], near(const Color.fromARGB(255, 196, 44, 44), 1));
      expect(colors[1], near(const Color.fromARGB(255, 40, 40, 200), 1));
      expect(colors[2], near(const Color.fromARGB(255, 40, 200, 40), 1));
      expect(colors[3], near(const Color.fromARGB(255, 240, 240, 240), 1));
    });

    test('a gradient counts as one colour, not as many small ones', () {
      // 60 個像素的深藍漸層分在好幾個桶裡，每桶都比 40 個紅少。
      final colors = coverColorsFromRgba(
        pixels(100, (i) {
          if (i >= 60) return red;
          final t = i / 60;
          return [
            (20 - 10 * t).round(),
            (36 - 21 * t).round(),
            (60 - 34 * t).round(),
            255,
          ];
        }),
      );
      expect(colors.first.h, inInclusiveRange(240, 270));
      expect(colors[1].toColor(), near(const Color.fromARGB(255, 200, 40, 40)));
    });

    test('a single-colour cover is filled up with lighter and darker shades '
        'of the same hue', () {
      final colors = coverColorsFromRgba(pixels(16, (_) => blue));
      expect(colors, hasLength(4));
      expect(colors[1].l, greaterThan(colors[0].l));
      expect(colors[2].l, lessThan(colors[0].l));
      expect(colors.map((c) => c.h).toSet(), hasLength(1));
    });

    test('transparent pixels and empty input give neutral greys', () {
      expect(
        coverColorsFromRgba(pixels(16, (_) => [255, 0, 0, 0])),
        neutralCover,
      );
      expect(coverColorsFromRgba(Uint8List(0)), neutralCover);
    });
  });

  group('coverColorsProvider', () {
    /// 左邊 3/4 是 [left]、右邊 1/4 是 [right] 的 64×64 PNG。
    Future<Uint8List> png(Color left, Color right) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
        ..drawRect(const Rect.fromLTWH(0, 0, 48, 64), Paint()..color = left)
        ..drawRect(const Rect.fromLTWH(48, 0, 16, 64), Paint()..color = right);
      final image = await recorder.endRecording().toImage(64, 64);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }

    ProviderContainer containerWith(ImageProvider Function(String) loader) {
      final container = ProviderContainer(
        overrides: [coverImageLoaderProvider.overrideWithValue(loader)],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('no cover url gives neutral greys', () async {
      final container = containerWith((_) => MemoryImage(Uint8List(0)));
      expect(
        await container.read(coverColorsProvider(null).future),
        neutralCover,
      );
    });

    testWidgets('a cover that fails to decode gives neutral greys', (
      tester,
    ) async {
      final container = containerWith(
        (_) => MemoryImage(Uint8List.fromList([1, 2, 3, 4, 5])),
      );
      final colors = await tester.runAsync(
        () => container.read(coverColorsProvider('cover').future),
      );
      expect(colors, neutralCover);
    });

    testWidgets('the first is the dominant colour of the cover', (
      tester,
    ) async {
      const dominant = Color(0xFFC83C3C);
      const other = Color(0xFF2850D2);
      final bytes = (await tester.runAsync(() => png(dominant, other)))!;
      final container = containerWith((_) => MemoryImage(bytes));

      final colors = await tester.runAsync(
        () => container.read(coverColorsProvider('cover').future),
      );

      expect(colors![0].toColor(), near(dominant));
      expect(colors[1].toColor(), near(other));
    });
  });
}

/// 整個畫面畫出來的 RGBA。
Future<ByteData> _drawn(WidgetTester tester) async {
  final view = tester.binding.renderViews.single;
  final layer = view.debugLayer! as OffsetLayer;
  return (await tester.runAsync(() async {
    final image = await layer.toImage(Offset.zero & view.size);
    final data = await image.toByteData();
    image.dispose();
    return data!;
  }))!;
}
