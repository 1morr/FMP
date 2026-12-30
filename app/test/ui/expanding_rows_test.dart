import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/expanding_rows.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:material_ui/material_ui.dart';

/// 展開的列（首頁的最近播放與榜、搜尋頁的分 P）裁掉的只有還沒讓出來的部分：
/// 鍵盤焦點的外框畫在列外面，貼著邊的列也要看得到整圈。
void main() {
  const paper = Color(0xFF101010);
  const picture = Key('picture');

  Future<void> pump(WidgetTester tester, {required bool expanded}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(
            brightness: Brightness.dark,
            density: Density.pointer,
          ),
          home: RepaintBoundary(
            key: picture,
            child: ColoredBox(
              color: paper,
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ExpandingRows(
                    expanded: expanded,
                    child: const FocusRing(
                      visible: true,
                      radius: 10,
                      child: SizedBox(width: 200, height: 60),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  /// [at] 那一點畫出來的顏色。
  Future<Color> Function(Offset at) reader(WidgetTester tester) {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(picture),
    );
    return (at) async => (await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final i = (at.dy.floor() * image.width + at.dx.floor()) * 4;
      image.dispose();
      return Color.fromARGB(
        255,
        bytes.getUint8(i),
        bytes.getUint8(i + 1),
        bytes.getUint8(i + 2),
      );
    }))!;
  }

  testWidgets('the focus ring of a row against the edge is drawn on all four '
      'sides', (tester) async {
    await pump(tester, expanded: true);
    final colorAt = reader(tester);
    final row = tester.getRect(find.byType(FocusRing));
    // 線在列外 2 到 4。
    final ring = row.inflate(FocusRing.offset + FocusRing.width / 2);
    for (final (side, at) in [
      ('left', ring.centerLeft),
      ('right', ring.centerRight),
      ('top', ring.topCenter),
      ('bottom', ring.bottomCenter),
    ]) {
      expect(await colorAt(at), isNot(paper), reason: side);
    }
  });

  testWidgets('while it opens, what has no room yet is still hidden', (
    tester,
  ) async {
    await pump(tester, expanded: false);
    await pump(tester, expanded: true);
    await tester.pump(const Duration(milliseconds: 40));
    final colorAt = reader(tester);
    final size = tester.getRect(find.byKey(const Key('expanding-rows-size')));
    expect(size.height, inExclusiveRange(0, 50));
    final ring = tester
        .getRect(find.byType(FocusRing))
        .inflate(FocusRing.offset + FocusRing.width / 2);
    expect(await colorAt(ring.bottomCenter), paper);
  });
}
