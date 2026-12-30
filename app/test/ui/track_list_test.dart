import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/ui/common/track_list.dart';

/// 清單變動時選取與焦點往哪裡去（`TrackListController.order`）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TrackListController<String> list;

  setUp(() {
    list = TrackListController(onPlay: (_) {}, onMenu: (_, _) {})
      ..order = ['a', 'b', 'c', 'd', 'e'];
  });
  tearDown(() => list.dispose());

  void pick(String key) => list.click(key, toggle: true, range: false);

  test('the selection follows the rows when they move', () {
    pick('d');
    pick('b');
    list.order = ['d', 'a', 'e', 'b', 'c'];
    expect(list.selected, ['d', 'b']);
    expect(list.anchor, 'b');
  });

  test('a row that is gone hands over to the next, or the one above', () {
    pick('d');
    list.order = ['a', 'b', 'c', 'e'];
    expect(
      [list.anchor, ...list.selected],
      [
        'e',
        ...['e'],
      ],
    );
    list.order = ['a', 'b', 'c'];
    expect(
      [list.anchor, ...list.selected],
      [
        'c',
        ...['c'],
      ],
    );
    list.order = [];
    expect([list.anchor, ...list.selected], [null, ...<String>[]]);
  });

  test('losing one of several keeps the others', () {
    pick('a');
    pick('c');
    list.order = ['a', 'b', 'd', 'e'];
    expect(list.selected, ['a']);
    expect(list.anchor, 'a');
  });

  group('after rows are removed one row is selected and has the focus', () {
    /// 一次移除（[together]）或一首一首移除選到的，直到清單空了。
    void removeAll({required bool together}) {
      while (list.order.isNotEmpty) {
        final gone = list.selected;
        expect(gone, isNotEmpty, reason: 'nothing to delete in ${list.order}');
        expect(gone, contains(list.anchor));
        if (together) {
          list.order = [...list.order.where((k) => !gone.contains(k))];
        } else {
          for (final key in gone) {
            list.order = [...list.order.where((k) => k != key)];
          }
        }
      }
      expect((list.anchor, list.count), (null, 0));
    }

    for (final together in [true, false]) {
      for (final picks in [
        ['b', 'd'], // 不相鄰，由上往下
        ['d', 'b'], // 由下往上
        ['b', 'c'], // 相鄰
        ['c', 'b'],
        ['a', 'e'], // 頭尾
        ['e', 'a'],
        ['d', 'e'], // 含最後一列
        ['e', 'c', 'a'],
        ['b', 'c', 'd', 'e'], // 剩一列
        ['e', 'd', 'c', 'b', 'a'], // 全部
        ['c'],
      ]) {
        test('$picks, ${together ? 'at once' : 'one by one'}', () {
          picks.forEach(pick);
          removeAll(together: together);
        });
      }
    }

    test('the row after the focused one is next, not where the clicks '
        'ended', () {
      pick('d');
      pick('b');
      list.order = ['a', 'c', 'e'];
      expect(list.selected, ['c']);
      pick('c');
      pick('a');
      pick('e');
      list.order = ['c'];
      expect(list.selected, ['c']);
    });

    test('a focused row that was unpicked is picked again when the others '
        'go', () {
      pick('b');
      pick('d');
      pick('b');
      expect((list.anchor, list.count), ('b', 1));
      list.order = ['a', 'b', 'c', 'e'];
      expect((list.anchor, list.selected.single), ('b', 'b'));
    });

    test('songs added or moved while deleting do not lose it', () {
      pick('c');
      list.order = ['a', 'b', 'x', 'd', 'e'];
      expect(list.selected, ['d']);
      list.order = ['e', 'd', 'a', 'b', 'x', 'y'];
      expect(list.selected, ['d']);
      list.order = ['e', 'a', 'b', 'x', 'y'];
      expect(list.selected, ['a']);
    });
  });

  testWidgets('with the focus but nothing selected, an arrow starts from the '
      'first row, or the one the page says', (tester) async {
    for (final (start, wanted) in [(null, 'a'), (() => 'c', 'c')]) {
      for (final key in [
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowUp,
      ]) {
        final list = TrackListController<String>(
          onPlay: (_) {},
          onMenu: (_, _) {},
          start: start,
        )..order = ['a', 'b', 'c', 'd'];
        await tester.pumpWidget(
          TrackList(controller: list, child: const SizedBox()),
        );
        list.focus.requestFocus();
        await tester.pump();
        expect(list.count, 0);
        await tester.sendKeyEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        expect(list.count, 0);
        await tester.sendKeyEvent(key);
        expect((list.anchor, list.selected.single), (wanted, wanted));
        await tester.pumpWidget(const SizedBox());
        list.dispose();
      }
    }
  });

  test('nothing selected stays nothing when the list changes', () {
    list.order = ['x', 'y'];
    expect((list.anchor, list.count), (null, 0));
  });
}
