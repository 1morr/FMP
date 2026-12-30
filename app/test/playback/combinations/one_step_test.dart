import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'operations.dart';
import 'scenario.dart';
import 'stages.dart';
import 'world.dart';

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

  // 要剛好在換到準備好的那首、正跳到拖去的位置時拖回開頭，上面的間隔碰不到。
  test('dragging away and back to the start while the next song is being '
      'switched to never shows the place in between (ISSUES 62)', () {
    fakeAsync((async) {
      final w = World(async);
      stages.singleWhere((s) => s.name == '播放中、下一首準備好了').enter(w);
      operations.singleWhere((o) => o.name == '下一首').run(w);
      for (final to in [const Duration(minutes: 5), Duration.zero]) {
        w
          ..run(const Duration(milliseconds: 10))
          ..press('拖', () => w.playback.seek(to), place: to)
          ..run(const Duration(milliseconds: 50));
      }
      w.run(const Duration(seconds: 2));
      expect(w.violations, isEmpty);
      w.close();
    });
  });

  // 沒有網路時後端也算「開始播了」，其實還沒出聲。
  for (final (name, between) in [
    ('it was dragged to', const <(String, Duration)>[]),
    ('it was dragged to while it was loading', [('拖到前面', second * 4)]),
  ]) {
    test('a parked song that has not sounded yet starts where $name when it is '
        'played again (ISSUES 70)', () {
      final found = scenario('暫停', [
        ('移除目前那首', second),
        ('拖到後面', second),
        ('繼續', const Duration(milliseconds: 1500)),
        ...between,
        ('點同一首', second * 4),
      ], offline: true).run();
      expect(found, isEmpty);
    });
  }
}
