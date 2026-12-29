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
    expect(list.anchor, 'd');
  });

  test('nothing selected stays nothing when the list changes', () {
    list.order = ['x', 'y'];
    expect((list.anchor, list.count), (null, 0));
  });
}
