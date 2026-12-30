import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/ui/common/hairline.dart';
import 'package:material_ui/material_ui.dart';

/// 分隔線在任何放大比例都一樣粗、一樣深，不會糊成兩個像素。
void main() {
  /// 一排線從 [offset] 開始、每 [step] 一條，畫出來後中間那一直行的灰階。
  Future<List<int>> column(
    WidgetTester tester, {
    required Size window,
    double? fixed,
    double offset = 0,
  }) async {
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = window * 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      InterfaceScale(
        fixed: fixed,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ColoredBox(
            color: const Color(0xffffffff),
            child: Column(
              children: [
                SizedBox(height: offset),
                for (var i = 0; i < 12; i++) ...[
                  const SizedBox(height: 17),
                  const Hairline(color: Color(0xff000000)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    final view = tester.binding.renderViews.single;
    // ignore: invalid_use_of_protected_member -- 要整個畫面的像素
    final layer = view.layer! as OffsetLayer;
    final pixels = await tester.runAsync(() async {
      final image = await layer.toImage(const Rect.fromLTWH(100, 0, 1, 600));
      final bytes = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      image.dispose();
      return bytes!;
    });
    return [for (var y = 0; y < 600; y++) pixels!.getUint8(y * 4)];
  }

  for (final fixed in [1.05, 1.1, 1.137, 1.2, 1.4]) {
    testWidgets('is one sharp pixel at $fixed', (tester) async {
      for (final offset in [0.0, .3, 1.7]) {
        final grey = await column(
          tester,
          window: const Size(1440, 900),
          fixed: fixed,
          offset: offset,
        );
        expect(grey.toSet(), {0, 255}, reason: 'offset $offset');
        expect(grey.where((v) => v == 0), hasLength(12));
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  testWidgets('is drawn as before at 100%', (tester) async {
    final grey = await column(
      tester,
      window: const Size(1440, 810),
      offset: .25,
    );
    // 沒對齊的線照舊糊成兩個像素：不動現在的畫面。
    expect(grey, isNot(contains(0)));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
