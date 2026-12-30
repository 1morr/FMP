import 'package:flutter_test/flutter_test.dart';

import 'operations.dart';
import 'scenario.dart';
import 'stages.dart';

/// 播放的每個階段 × 每個操作 × 有沒有網路（票 084）。規則在 `world.dart` 的
/// `Rule`，假的外面在 `fakes.dart`。
void main() {
  test('every stage, every operation, with and without a network', () {
    final (:count, hits: _) = runAll(oneStep());
    // ignore: avoid_print
    print('一步：${stages.length} 階段 × ${operations.length} 操作 × 2 = $count 種');
  });

  test('loads that never return when replaced (issue 49): everything else '
      'still holds', () {
    final (:count, hits: _) = runAll(oneStep(), supersededLoadsHang: true);
    // ignore: avoid_print
    print('一步，被取代的載入不回來：$count 種');
  });
}
