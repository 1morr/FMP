import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';

/// 整份播：後面幾頁讀到時接在哪裡（[Queue.fill]）。
void main() {
  Track track(String id) => Track(
    ref: TrackRef(pluginId: 'p', trackId: id),
    title: id,
    author: '',
  );
  List<Track> tracks(String ids) => [for (final id in ids.split('')) track(id)];
  String order(Queue q) => q.entries.map((e) => e.track.title).join();
  Set<int> ids(Queue q) => {for (final e in q.entries) e.id};

  test('a new list replaces everything, keeps repeat, turns shuffle off', () {
    final old = Queue.empty
        .add(tracks('xyz'))
        .withRepeat(Repeat.all)
        .shuffle(Random(1));
    final queue = old.replacedWith(tracks('abc'));
    expect(order(queue), 'abc');
    expect(queue.currentIndex, 0);
    expect(queue.repeat, Repeat.all);
    expect(queue.shuffled, isFalse);
    expect(ids(queue).intersection(ids(old)), isEmpty);
  });

  test('more go behind the last one of the list, before what was added', () {
    final list = Queue.empty.replacedWith(tracks('abc'));
    final queue = list.add(tracks('X')).playNext(tracks('N'));
    expect(order(queue.fill(tracks('de'), siblings: ids(list))), 'aNbcdeX');
  });

  test('never before the one that is playing', () {
    final list = Queue.empty.replacedWith(tracks('ab'));
    final queue = list.add(tracks('XY')).jumpTo(2);
    final filled = queue.fill(tracks('cd'), siblings: ids(list));
    expect(order(filled), 'abXcdY');
    expect(filled.current!.track.title, 'X');
  });

  test('with the list removed they go behind the one that is playing', () {
    final list = Queue.empty.replacedWith(tracks('ab'));
    final queue = list.add(tracks('X')).remove(0).remove(0);
    expect(order(queue.fill(tracks('c'), siblings: ids(list))), 'Xc');
  });

  test('shuffled: they mix into what is left, and unshuffling restores '
      'the order of the list', () {
    final list = Queue.empty.replacedWith(tracks('abcd'));
    var queue = list
        .add(tracks('X'))
        .jumpTo(1)
        .shuffle(Random(3))
        .playNext(tracks('N'));
    var siblings = ids(list);
    for (final page in ['efgh', 'ijkl']) {
      final before = queue.nextEntryId;
      queue = queue.fill(
        tracks(page),
        siblings: siblings,
        random: Random(before),
      );
      siblings = {
        ...siblings,
        for (var id = before; id < queue.nextEntryId; id++) id,
      };
    }
    expect(order(queue), startsWith('bN'));
    expect(order(queue).split('').toSet(), 'abcdefghijklXN'.split('').toSet());
    expect(order(queue), isNot(contains('efgh')));
    expect(order(queue.unshuffle()), 'abNcdefghijklX');
  });

  test('shuffled page by page, every track is as likely at every place', () {
    // 目前那首固定是 a；其餘 b–h 分三頁來，每個位置都該差不多一樣多。
    const runs = 7000;
    final random = Random(7);
    final counts = <String, List<int>>{
      for (final id in 'bcdefgh'.split('')) id: List.filled(7, 0),
    };
    for (var i = 0; i < runs; i++) {
      final list = Queue.empty.replacedWith(tracks('abc'));
      final queue = list
          .shuffle(random)
          .fill(tracks('def'), siblings: ids(list), random: random)
          .fill(tracks('gh'), siblings: ids(list), random: random);
      for (final (at, entry) in queue.entries.skip(1).indexed) {
        counts[entry.track.title]![at]++;
      }
    }
    for (final MapEntry(:key, :value) in counts.entries) {
      for (final n in value) {
        expect(n, closeTo(runs / 7, 150), reason: '$key: $value');
      }
    }
  });
}
