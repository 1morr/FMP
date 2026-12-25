import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:material_ui/material_ui.dart';

/// 在 [at] 轉滑鼠滾輪；不按下，鍵盤焦點留在原處。
Future<void> wheelAt(WidgetTester tester, Offset at, Offset delta) async {
  final mouse = TestPointer(1, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(mouse.hover(at));
  await tester.sendEventToBinding(mouse.scroll(delta));
  await tester.pumpAndSettle();
}

/// 滾輪把整頁捲到底（[top] 時到頂）。清單的總長在捲到之前是估的，所以多捲
/// 幾次。
Future<void> wheelToEnd(WidgetTester tester, {bool top = false}) async {
  for (var i = 0; i < 3; i++) {
    await wheelAt(
      tester,
      tester.view.physicalSize.center(Offset.zero),
      Offset(0, top ? -1e6 : 1e6),
    );
  }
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

/// 選取的列被捲遠、清單已經把它卸掉（[table] 是表格的焦點名稱，頁面第一個
/// 捲動區是清單）：↓、↑、選單鍵、Tab 與 Shift+Tab 走進表格，都要把它捲到
/// 看得到的地方並畫外框，途中不能把中間的列一一建出來。
///
/// 開始時表格有鍵盤焦點，選取的是第一列；[row] 是第幾首（從 1 數）的列，
/// [isRow] 認得出表格的一列，[menuItem] 是選單裡的一項。
Future<void> expectFarRowsComeBack(
  WidgetTester tester, {
  required String table,
  required Finder Function(int number) row,
  required bool Function(Widget widget) isRow,
  required String menuItem,
}) async {
  final height = tester.view.physicalSize.height;
  bool inTable() => FocusManager.instance.primaryFocus?.debugLabel == table;

  /// 滾輪捲到底（或回到頂），選取的列被卸掉。
  Future<void> leave(int number, {bool toTop = false}) async {
    await wheelToEnd(tester, top: toTop);
    expect(row(number), findsNothing, reason: 'row $number is still built');
  }

  /// 第 [number] 首有外框，沒被頂列與播放列（離底 16、高 64）蓋住。
  void expectRinged(int number) {
    final ring = find.byWidgetPredicate((w) => w is FocusRing && w.visible);
    expect(ring, findsOneWidget);
    expect(
      find.descendant(of: row(number), matching: ring),
      findsOneWidget,
      reason: 'the ring is not on row $number',
    );
    final rect = tester.getRect(ring);
    expect(rect.top, greaterThanOrEqualTo(58), reason: 'row $number');
    expect(rect.bottom, lessThanOrEqualTo(height - 80), reason: 'row $number');
  }

  /// 按鍵，回傳途中建了（或重建了）幾次列。
  Future<int> press(LogicalKeyboardKey key, {bool shift = false}) async {
    var built = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (isRow(element.widget)) built++;
    };
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    debugOnRebuildDirtyWidget = null;
    return built;
  }

  Future<void> walkInto({required bool back}) async {
    await press(LogicalKeyboardKey.tab, shift: !back);
    for (var i = 0; i < 120 && !inTable(); i++) {
      await press(LogicalKeyboardKey.tab, shift: back);
    }
    expect(inTable(), isTrue);
  }

  await leave(1);
  // 一個畫面放不到 30 列，建兩三次也不會到 120。
  expect(await press(LogicalKeyboardKey.arrowDown), lessThan(120));
  expectRinged(2);
  await press(LogicalKeyboardKey.arrowDown);
  expectRinged(3);
  await leave(3);
  expect(await press(LogicalKeyboardKey.arrowUp), lessThan(120));
  expectRinged(2);

  await leave(2);
  await press(LogicalKeyboardKey.f10, shift: true);
  expect(find.text(menuItem), findsWidgets);
  await press(LogicalKeyboardKey.escape);
  expect(find.text(menuItem), findsNothing);
  expectRinged(2);

  for (final back in [false, true]) {
    await leave(2);
    await walkInto(back: back);
    expectRinged(2);
  }
}
