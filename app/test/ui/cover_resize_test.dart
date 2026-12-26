import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:material_ui/material_ui.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

void main() {
  for (final crossFade in [false, true]) {
    testWidgets(
      'dragging the window never fades a shown cover again (crossFade: $crossFade)',
      (tester) async {
        Widget at(double size) => ProviderScope(
          overrides: [
            coverImageLoaderProvider.overrideWithValue(
              (_) => MemoryImage(_png),
            ),
          ],
          child: MaterialApp(
            theme: buildTheme(
              brightness: Brightness.dark,
              density: Density.pointer,
            ),
            home: Center(
              child: Cover(
                url: 'https://example.com/a',
                size: size,
                radius: 12,
                crossFade: crossFade,
              ),
            ),
          ),
        );
        Future<void> load() async {
          for (var i = 0; i < 6; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump(const Duration(milliseconds: 60));
          }
        }

        double shown() => tester
            .widgetList<FadeTransition>(
              find.descendant(
                of: find.byType(Cover),
                matching: find.byType(FadeTransition),
              ),
            )
            .fold(1.0, (v, f) => v * f.opacity.value);
        await tester.pumpWidget(at(150));
        await load();
        expect(shown(), 1);
        for (var size = 151.0; size < 230; size += 3) {
          await tester.pumpWidget(at(size));
          await tester.pump(const Duration(milliseconds: 16));
          expect(shown(), 1, reason: 'at $size');
        }
      },
    );
  }
}
