import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/ui/common/row_selection.dart';

void main() {
  const order = ['a', 'b', 'c', 'd', 'e'];
  List<String> picked(RowSelection<String> s) =>
      order.where(s.contains).toList();

  test('⌘ adds and removes one; ⇧ takes the run from the last one clicked', () {
    final s = RowSelection<String>()
      ..click('b', order, toggle: true, range: false)
      ..click('d', order, toggle: true, range: false);
    expect(picked(s), ['b', 'd']);
    s.click('b', order, toggle: true, range: false);
    expect(picked(s), ['d']);
    expect(s.anchor, 'b');
    s.click('d', order, toggle: false, range: true);
    expect(picked(s), ['b', 'c', 'd']);
    s.click('a', order, toggle: false, range: true);
    expect(picked(s), ['a', 'b']);
  });

  test('⇧ with nothing to start from picks that one', () {
    final s = RowSelection<String>()
      ..click('c', order, toggle: false, range: true);
    expect(picked(s), ['c']);
    expect(s.anchor, 'c');
  });

  test('rows that left the list are no longer selected', () {
    final s = RowSelection<String>()
      ..click('b', order, toggle: false, range: false)
      ..click('d', order, toggle: false, range: true)
      ..retain(['a', 'c', 'e']);
    expect(picked(s), ['c']);
    expect(s.anchor, isNull);
  });
}
