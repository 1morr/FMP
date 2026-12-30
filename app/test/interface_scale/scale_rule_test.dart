import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/interface_scale.dart';

/// 視窗多大、介面放多大（決定 0153）。
void main() {
  double auto(double width, double height) =>
      interfaceScale(Size(width, height));

  group('auto', () {
    test('is 100% up to 1440x810', () {
      for (final (w, h) in [
        (360.0, 560.0),
        (599.0, 720.0),
        (1200.0, 700.0),
        (1440.0, 810.0),
      ]) {
        expect(auto(w, h), 1, reason: '$w x $h');
      }
    });

    test('stays at 100% when only one side grows', () {
      expect(auto(2560, 810), 1);
      expect(auto(1440, 1440), 1);
    });

    test('reaches 120% at 2560x1300 and stops there', () {
      expect(auto(2560, 1300), closeTo(1.2, 1e-9));
      expect(auto(2560, 1440), closeTo(1.2, 1e-9));
      expect(auto(5120, 2880), closeTo(1.2, 1e-9));
    });

    test('takes the side that has grown less', () {
      expect(auto(2000, 1300), closeTo(1.1, 1e-9));
      expect(auto(2560, 1055), closeTo(1.1, 1e-9));
    });

    test('grows in steps too small to see, never backwards', () {
      var last = 1.0;
      for (var i = 0; i <= 1120; i++) {
        final scale = auto(1440.0 + i, 810 + i * 490 / 1120);
        expect(scale - last, inInclusiveRange(0, interfaceScaleStep + 1e-9));
        final steps = (scale - 1) / interfaceScaleStep;
        expect(steps, closeTo(steps.roundToDouble(), 1e-6));
        last = scale;
      }
      expect(last, closeTo(1.2, 1e-9));
    });

    test('without steps it is continuous', () {
      const window = Size(1501, 1300);
      expect(
        interfaceScale(window, step: 0),
        closeTo(1 + .2 * 61 / 1120, 1e-12),
      );
    });
  });

  group('a fixed size', () {
    test('does not follow the window', () {
      for (final window in [const Size(1440, 810), const Size(2560, 1440)]) {
        expect(interfaceScale(window, fixed: 1.3), 1.3);
        expect(interfaceScale(window, fixed: 1), 1);
      }
    });

    test('falls back to the largest that fits, never to the phone layout', () {
      expect(
        interfaceScale(const Size(720, 900), fixed: 1.4),
        closeTo(1.2, 1e-6),
      );
      expect(
        interfaceScale(const Size(1200, 672), fixed: 1.4),
        closeTo(1.2, 1e-6),
      );
      for (var width = 600.0; width <= 1200; width += 1) {
        final scale = interfaceScale(Size(width, 900), fixed: 1.4);
        expect(width / scale, greaterThanOrEqualTo(600));
      }
    });

    test('is 100% in a phone sized window', () {
      expect(interfaceScale(const Size(599, 900), fixed: 1.4), 1);
      expect(interfaceScale(const Size(360, 560), fixed: 1.4), 1);
    });
  });
}
