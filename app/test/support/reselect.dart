import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 焦點回到清單的一條路：`go` 走完後還選著 `left`；接著 ⇧ 點一列，從 `from` 那列
/// 選到它，null 是只選它。
typedef WayBack = ({
  String name,
  Future<void> Function() go,
  Set<String> left,
  String? from,
});

/// 走完 [way] 之後按 ⌘ 或 ⇧ 點選，只多出點到的：單獨按下、放開修飾鍵都不改變
/// 選取。[selected] 是現在選取的列，[row] 找一列，[pick] 是還沒選到、由上到下的
/// 兩列，[order] 是畫面上由上到下的列。
Future<void> expectOnlyPicked(
  WidgetTester tester,
  WayBack way, {
  required Set<String> Function() selected,
  required Finder Function(String title) row,
  required (String, String) pick,
  required bool range,
  required List<String> order,
}) async {
  final reason = '${way.name}, ${range ? 'shift' : 'command'}';
  Future<void> settle() async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> click(String title) async {
    await tester.tap(row(title), kind: PointerDeviceKind.mouse);
    await settle();
  }

  await way.go();
  await settle();
  expect(selected(), way.left, reason: '$reason: before');
  // 別的修飾鍵也一樣。
  for (final key in [
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.capsLock,
    if (range) LogicalKeyboardKey.metaRight else LogicalKeyboardKey.shiftRight,
  ]) {
    await tester.sendKeyEvent(key);
    await settle();
    expect(selected(), way.left, reason: '$reason: ${key.keyLabel}');
  }
  final key = range
      ? LogicalKeyboardKey.shiftLeft
      : LogicalKeyboardKey.metaLeft;
  await tester.sendKeyDownEvent(key);
  await settle();
  expect(selected(), way.left, reason: '$reason: held');
  final wanted = {...way.left};
  if (range) {
    await click(pick.$2);
    final to = order.indexOf(pick.$2);
    final from = way.from == null ? to : order.indexOf(way.from!);
    wanted.addAll(order.sublist(from, to + 1));
  } else {
    await click(pick.$1);
    await click(pick.$2);
    wanted.addAll({pick.$1, pick.$2});
  }
  expect(selected(), wanted, reason: '$reason: picked');
  await tester.sendKeyUpEvent(key);
  await settle();
  expect(selected(), wanted, reason: '$reason: released');
}
