import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 在 [at] 轉滑鼠滾輪；不按下，鍵盤焦點留在原處。
Future<void> wheelAt(WidgetTester tester, Offset at, Offset delta) async {
  final mouse = TestPointer(1, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(mouse.hover(at));
  await tester.sendEventToBinding(mouse.scroll(delta));
  await tester.pumpAndSettle();
}

/// 切到別的 App 再回來：框架會收走焦點，回來時還給原來的東西。
Future<void> switchApps(WidgetTester tester) async {
  // 測試裡才改成桌面平台時，框架還沒開始聽 App 的切換。
  FocusManager.instance.listenToApplicationLifecycleChangesIfSupported();
  final focused = FocusManager.instance.primaryFocus;
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  await tester.pumpAndSettle();
  expect(FocusManager.instance.primaryFocus, isNot(focused));
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
  expect(FocusManager.instance.primaryFocus, focused);
}

/// 在 [target] 按右鍵開選單（裡面有「加入佇列」或「從佇列移除」），再按
/// Esc 關掉：焦點也是由框架還回去。
Future<void> openAndCloseMenu(WidgetTester tester, Finder target) async {
  final item = find.textContaining(RegExp('^(加入佇列|從佇列移除)\$'));
  await tester.tap(target, buttons: kSecondaryButton);
  await tester.pumpAndSettle();
  expect(item, findsOneWidget);
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  expect(item, findsNothing);
}

/// [row] 所在的表格有鍵盤焦點、選取的是 [row]。用滾輪把它捲到頂列底下
/// （[under] 是假）或播放列底下，切 App 回來後頁面要留在原處；之後按 ↓，
/// 選取的那列（[next]）才捲出來。
Future<void> expectTableStaysWhenFocusReturns(
  WidgetTester tester, {
  required Finder row,
  required Finder next,
  required bool under,
}) async {
  final height = tester.view.physicalSize.height;
  final position = Scrollable.of(tester.element(row)).position;
  final rect = tester.getRect(row);
  await wheelAt(
    tester,
    rect.center,
    Offset(0, under ? rect.top - (height - 10) : rect.bottom - 10),
  );
  final left = position.pixels;
  expect(
    tester.getRect(row).overlaps(Rect.fromLTRB(0, 58, 9999, height - 80)),
    isFalse,
  );

  await switchApps(tester);
  expect(position.pixels, left);

  await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
  await tester.pumpAndSettle();
  // 頂列到 58；播放列離底 16、高 64。
  expect(tester.getRect(next).top, greaterThanOrEqualTo(58));
  expect(tester.getRect(next).bottom, lessThanOrEqualTo(height - 80));
}
