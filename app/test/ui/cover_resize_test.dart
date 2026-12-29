import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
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

  testWidgets('a big cover shows the small one already on screen until it has '
      'loaded, never the bare background', (tester) async {
    Widget app({required bool panel}) => ProviderScope(
      overrides: [
        coverImageLoaderProvider.overrideWithValue(
          (url) => url.endsWith('/large') ? _NeverLoads() : MemoryImage(_png),
        ),
      ],
      child: MaterialApp(
        theme: buildTheme(
          brightness: Brightness.dark,
          density: Density.pointer,
        ),
        home: Row(
          children: [
            const Cover(url: 'https://example.com/a', size: 44, radius: 10),
            if (panel)
              const Cover(
                url: 'https://example.com/a/large',
                previewUrl: 'https://example.com/a',
                size: 300,
                radius: 12,
                crossFade: true,
              ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(app(panel: false));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    await tester.pumpWidget(app(panel: true));
    final shown = tester
        .widgetList<RawImage>(
          find.descendant(
            of: find.byType(Cover).last,
            matching: find.byType(RawImage),
          ),
        )
        .where((image) => image.image != null);
    expect(shown, hasLength(1));
    expect(
      find.descendant(
        of: find.byType(Cover).last,
        matching: find.byWidgetPredicate(
          (w) => w is Image && !w.excludeFromSemantics,
        ),
      ),
      findsNothing,
    );
  });

  for (final crossFade in [false, true]) {
    testWidgets('a big cover that fails to load keeps the small one '
        '(crossFade: $crossFade)', (tester) async {
      Widget app(String? big, {String? small = 'https://example.com/a'}) =>
          ProviderScope(
            overrides: [
              coverImageLoaderProvider.overrideWithValue(
                (url) => url.endsWith('/large') ? _Fails() : MemoryImage(_png),
              ),
            ],
            child: MaterialApp(
              theme: buildTheme(
                brightness: Brightness.dark,
                density: Density.pointer,
              ),
              home: Row(
                children: [
                  const Cover(
                    url: 'https://example.com/a',
                    size: 44,
                    radius: 10,
                  ),
                  if (big != null)
                    Cover(
                      url: big,
                      previewUrl: small,
                      size: 300,
                      radius: 12,
                      crossFade: crossFade,
                    ),
                ],
              ),
            ),
          );
      Future<void> load() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      /// 大封面那一格現在看得到的圖有幾張。
      int shown() => tester
          .widgetList<RawImage>(
            find.descendant(
              of: find.byType(Cover).last,
              matching: find.byType(RawImage),
            ),
          )
          .where((image) => image.image != null)
          .length;

      /// 大封面那一格用到的解碼大小。
      Iterable<int?> decoded() => tester
          .widgetList<Image>(
            find.descendant(
              of: find.byType(Cover).last,
              matching: find.byType(Image),
            ),
          )
          .map((image) => (image.image as ResizeImage).width)
          .toList();

      await tester.pumpWidget(app(null));
      await load();
      await tester.pumpWidget(app('https://example.com/a/large'));
      await load();
      expect(shown(), isPositive, reason: 'on its first song');
      // 照需要的大小解碼，不是把清單上那張小圖放大。
      expect(
        decoded(),
        contains(Cover.decodeSize(300 * tester.view.devicePixelRatio)),
      );

      // 換歌：另一張大封面也失敗。
      await tester.pumpWidget(app('https://example.com/b/large'));
      await load();
      expect(shown(), isPositive, reason: 'after changing songs');

      // 連小封面都沒有：照舊是底色。
      await tester.pumpWidget(app('https://example.com/c/large', small: null));
      await load();
      expect(shown(), 0);
      expect(tester.takeException(), isNull);
    });
  }
}

/// 載入失敗的圖。
class _Fails extends ImageProvider<_Fails> {
  @override
  Future<_Fails> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Fails key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(
        Future<ImageInfo>.error(StateError('no cover')),
      );
}

/// 一直載入中的圖。
class _NeverLoads extends ImageProvider<_NeverLoads> {
  @override
  Future<_NeverLoads> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _NeverLoads key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(Completer<ImageInfo>().future);
}
