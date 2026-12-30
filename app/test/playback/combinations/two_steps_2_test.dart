import 'package:flutter_test/flutter_test.dart';

import 'scenario.dart';

/// 兩步的組合，第 3 份（共 4 份，分檔才會並行）。
void main() {
  test('two operations in a row, part 3 of 4', () {
    final (:count, hits: _) = runAll(twoSteps(2, of: 4));
    // ignore: avoid_print
    print('兩步，第 3 份：$count 種');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
