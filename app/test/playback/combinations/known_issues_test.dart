import 'package:flutter_test/flutter_test.dart';

import 'scenario.dart';
import 'world.dart';

/// [knownIssues] 每一條最短的重現。修好了這裡會紅：把那一條從 [knownIssues] 與這裡
/// 刪掉，組合測試就開始守著它。
void main() {
  const now = Duration.zero;
  const later = Duration(seconds: 4);

  final shortest = {
    48: scenario('播放中、下一首還沒準備好', [('音源有一次連不上', later)]),
    49: scenario('出錯後正在看有沒有網路', [('點同一首', later), ('下一首', later)]),
    56: scenario('播放中、下一首還沒準備好', [('斷網', later)]),
    endedThenBroke: scenario('佇列播完', [('播放器自己出錯', later)]),
    leftWhileSwitching: scenario('播放中、下一首準備好了', [
      ('下一首', now),
      ('下一首', later),
    ], offline: true),
    placeOfAnotherEntry: scenario('重開後還原', [
      ('清空', now),
      ('把第二首再插到下一首', later),
    ]),
    placeOfSameSong: scenario('試聽佇列目前那首時重開', [
      ('點同一首', const Duration(milliseconds: 250)),
      ('關掉再開', later),
    ]),
    draggedBack: scenario('拖動還沒跳完', [('拖出去馬上拖回來', later)]),
  };

  test('every known issue has a scenario here', () {
    expect(shortest.keys.toSet(), knownIssues.keys.toSet());
  });

  for (final MapEntry(key: issue, value: scenario) in shortest.entries) {
    test('issue $issue is still there: $scenario', () {
      final hits = <int>{};
      final others = scenario.run(supersededLoadsHang: issue == 49, hits: hits);
      expect(others, isEmpty);
      expect(hits, contains(issue), reason: '修好了：從 knownIssues 與這裡刪掉');
    });
  }
}
