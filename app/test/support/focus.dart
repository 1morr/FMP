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

/// 有表格的一頁，給 [menuKeyCases] 用。開始時表格有鍵盤焦點、選取第 1 列，
/// 內容比畫面長。
class TablePage {
  const TablePage({
    required this.row,
    required this.menuItem,
    required this.shrink,
    this.lastRow,
  });

  /// 第幾首（從 1 數）的列。
  final Finder Function(int number) row;

  /// 選單裡的一項，每一層選單有一個。
  final String menuItem;

  /// 捲到底時看得到的列；底部不是列的頁面是 null。
  final int? lastRow;

  /// 把清單變短到只剩幾首，選取的那首不一定還在。
  final void Function() shrink;
}

/// 選單鍵（Shift+F10）與捲動等待的那幾幀：三頁（首頁、佇列、搜尋）的行為
/// 要一致，各自用同一組情況測。
final menuKeyCases =
    <String, Future<void> Function(WidgetTester tester, TablePage page)>{
      'opens without waiting when the row is in sight': (tester, page) async {
        await _menuKey(tester);
        await tester.pump();
        expect(find.text(page.menuItem), findsOneWidget);
        await _expectOneMenu(tester, page);
      },
      for (final far in [false, true])
        'pressed twice opens one menu${far ? ' for a row far away' : ''}':
            (tester, page) async {
              if (far) await wheelToEnd(tester);
              await _menuKey(tester);
              await _menuKey(tester);
              await _expectOneMenu(tester, page);
            },
      for (final far in [false, true])
        'held down opens one menu${far ? ' for a row far away' : ''}':
            (tester, page) async {
              if (far) await wheelToEnd(tester);
              const key = LogicalKeyboardKey.contextMenu;
              await tester.sendKeyDownEvent(key);
              for (var i = 0; i < 3; i++) {
                await tester.sendKeyRepeatEvent(key);
              }
              await tester.pump();
              await tester.sendKeyRepeatEvent(key);
              await tester.sendKeyUpEvent(key);
              await _expectOneMenu(tester, page);
            },
      'opens again after it was closed': (tester, page) async {
        for (var i = 0; i < 2; i++) {
          await _menuKey(tester);
          await _expectOneMenu(tester, page);
        }
      },
      for (final root in [false, true])
        'does not open over ${root ? 'the player' : 'another page'} pushed '
            'meanwhile': (tester, page) async {
          final position = await _scrollAway(tester, page);
          final left = position.pixels;
          await _menuKey(tester);
          _push(root: root);
          await tester.pumpAndSettle();
          expect(find.text('another page'), findsOneWidget);
          expect(find.text(page.menuItem), findsNothing);
          expect(position.pixels, left);
        },
      'does not open once the selection moved on': (tester, page) async {
        await _scrollAway(tester, page);
        await _menuKey(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(find.text(page.menuItem), findsNothing);
        expectRingInSight(tester, page.row(2));
      },
      'does not open once another row was clicked': (tester, page) async {
        if (page.lastRow case final last?) {
          await _scrollAway(tester, page);
          await _menuKey(tester);
          // 按住 ⌘ 點是選取。
          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await tester.tap(page.row(last), kind: PointerDeviceKind.mouse);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
          await tester.pumpAndSettle();
          expect(find.text(page.menuItem), findsNothing);
        }
      },
      'does not open once the table lost the focus': (tester, page) async {
        await _scrollAway(tester, page);
        await _menuKey(tester);
        FocusManager.instance.primaryFocus!.unfocus();
        await tester.pumpAndSettle();
        expect(find.text(page.menuItem), findsNothing);
      },
      'an arrow key does not scroll the page after it was left':
          (tester, page) async {
            final position = await _scrollAway(tester, page);
            final left = position.pixels;
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            _push(root: false);
            await tester.pumpAndSettle();
            expect(find.text('another page'), findsOneWidget);
            expect(position.pixels, left);
          },
      'quick arrow keys end on the last selected row': (tester, page) async {
        await _scrollAway(tester, page);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expectRingInSight(tester, page.row(4));
      },
      for (final menu in [false, true])
        'the list may shrink while ${menu ? 'the menu' : 'an arrow key'} waits':
            (tester, page) async {
              final position = await _scrollAway(tester, page);
              if (menu) {
                await _menuKey(tester);
              } else {
                await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
              }
              page.shrink();
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              expect(
                position.pixels,
                inInclusiveRange(0, position.maxScrollExtent),
              );
              expect(
                find.text(page.menuItem).evaluate().length,
                lessThanOrEqualTo(1),
              );
            },
    };

/// 畫面上唯一的外框在 [row] 上，沒被頂列與播放列（離底 16、高 64）蓋住。
void expectRingInSight(WidgetTester tester, Finder row) {
  final ring = find.byWidgetPredicate((w) => w is FocusRing && w.visible);
  expect(ring, findsOneWidget);
  expect(find.descendant(of: row, matching: ring), findsOneWidget);
  final rect = tester.getRect(ring);
  expect(rect.top, greaterThanOrEqualTo(58));
  expect(rect.bottom, lessThanOrEqualTo(tester.view.physicalSize.height - 80));
}

/// 按一下 Shift+F10，不等下一幀。
Future<void> _menuKey(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.f10);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
}

/// 只有一層選單，按一次 Esc 就關掉。
Future<void> _expectOneMenu(WidgetTester tester, TablePage page) async {
  await tester.pumpAndSettle();
  expect(find.text(page.menuItem), findsOneWidget);
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  expect(find.text(page.menuItem), findsNothing);
}

/// 把第 1 列捲到看不到的地方，回傳頁面的捲動位置。
Future<ScrollPosition> _scrollAway(WidgetTester tester, TablePage page) async {
  final position = tester
      .state<ScrollableState>(
        find.ancestor(of: page.row(1), matching: find.byType(Scrollable)).first,
      )
      .position;
  await wheelToEnd(tester);
  final row = page.row(1);
  expect(
    row.evaluate().isEmpty || tester.getRect(row).bottom < 58,
    isTrue,
    reason: 'row 1 is still in sight',
  );
  return position;
}

/// 從有焦點的地方換到另一頁：外殼裡的一頁，或蓋住整個外殼的（[root]）。
void _push({required bool root}) {
  final context = FocusManager.instance.primaryFocus!.context!;
  Navigator.of(context, rootNavigator: root).push(
    MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Center(child: Text('another page'))),
    ),
  );
}
