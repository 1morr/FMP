import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';

/// 佇列的規則（brief〈播放〉，`GLOSSARY.md`〈佇列〉）：不隨機、不循環。
void main() {
  Track track(String id) => Track(
    ref: TrackRef(pluginId: 'p', trackId: id),
    title: id,
    author: 'a',
  );

  List<String> ids(Queue queue) => [
    for (final entry in queue.entries) entry.track.ref.trackId,
  ];
  String? current(Queue queue) => queue.current?.track.ref.trackId;

  Queue queueOf(List<String> trackIds, {int current = 0}) {
    var queue = Queue.empty.add([for (final id in trackIds) track(id)]);
    for (var i = 0; i < current; i++) {
      queue = queue.next()!;
    }
    return queue;
  }

  group('add', () {
    test('an empty queue makes the first added track current', () {
      final queue = Queue.empty.add([track('a'), track('b')]);
      expect(ids(queue), ['a', 'b']);
      expect(current(queue), 'a');
    });

    test('appends after the last track without moving current', () {
      final queue = queueOf(['a', 'b'], current: 1).add([track('c')]);
      expect(ids(queue), ['a', 'b', 'c']);
      expect(current(queue), 'b');
    });

    test('the same track can be queued twice as separate entries', () {
      final queue = Queue.empty.add([track('a')]).add([track('a')]);
      expect(ids(queue), ['a', 'a']);
      expect(queue.entries.first.id, isNot(queue.entries.last.id));
    });
  });

  group('playNext', () {
    test('inserts right after the current track, in order', () {
      final queue = queueOf(['a', 'b', 'c']).playNext([track('x'), track('y')]);
      expect(ids(queue), ['a', 'x', 'y', 'b', 'c']);
      expect(current(queue), 'a');
    });

    test('an empty queue makes the inserted track current', () {
      final queue = Queue.empty.playNext([track('x')]);
      expect(ids(queue), ['x']);
      expect(current(queue), 'x');
    });
  });

  group('next and previous', () {
    test('next moves to the following track', () {
      expect(current(queueOf(['a', 'b']).next()!), 'b');
    });

    test('there is no next after the last track', () {
      final queue = queueOf(['a', 'b'], current: 1);
      expect(queue.hasNext, isFalse);
      expect(queue.next(), isNull);
    });

    test('previous moves to the track before', () {
      expect(current(queueOf(['a', 'b'], current: 1).previous()!), 'a');
    });

    test('there is no previous before the first track', () {
      final queue = queueOf(['a', 'b']);
      expect(queue.hasPrevious, isFalse);
      expect(queue.previous(), isNull);
    });

    test('an empty queue has neither', () {
      expect(Queue.empty.current, isNull);
      expect(Queue.empty.hasNext, isFalse);
      expect(Queue.empty.hasPrevious, isFalse);
    });
  });

  group('upcoming (the track next will play, for preloading)', () {
    String? upcoming(Queue queue) => queue.upcoming?.track.ref.trackId;

    test('is the following track', () {
      expect(upcoming(queueOf(['a', 'b', 'c'])), 'b');
    });

    test('is nothing after the last track', () {
      expect(upcoming(queueOf(['a', 'b'], current: 1)), isNull);
    });

    test('wraps to the first track with list repeat', () {
      final queue = queueOf(['a', 'b'], current: 1).withRepeat(Repeat.all);
      expect(upcoming(queue), 'a');
    });

    test('is unknown at the end of a shuffled list repeat: the next round is '
        'shuffled again', () {
      var queue = queueOf(['a', 'b', 'c']).withRepeat(Repeat.all);
      queue = queue.shuffle(Random(1));
      queue = queue.jumpTo(queue.entries.length - 1);
      expect(queue.upcoming, isNull);
    });

    test('is nothing in an empty queue', () {
      expect(Queue.empty.upcoming, isNull);
    });
  });

  test('jumpTo makes any entry current', () {
    expect(current(queueOf(['a', 'b', 'c']).jumpTo(2)), 'c');
  });

  group('move', () {
    test('moving a later track up keeps the same current track', () {
      final queue = queueOf(['a', 'b', 'c', 'd'], current: 1).move(3, 0);
      expect(ids(queue), ['d', 'a', 'b', 'c']);
      expect(current(queue), 'b');
    });

    test('moving the current track carries current with it', () {
      final queue = queueOf(['a', 'b', 'c'], current: 0).move(0, 2);
      expect(ids(queue), ['b', 'c', 'a']);
      expect(current(queue), 'a');
      expect(queue.hasNext, isFalse);
    });

    test('dragging a track above current makes it played', () {
      final queue = queueOf(['a', 'b', 'c'], current: 1).move(2, 0);
      expect(ids(queue), ['c', 'a', 'b']);
      expect(queue.currentIndex, 2);
      expect(queue.hasNext, isFalse);
    });
  });

  group('moveToNext', () {
    test('a later track lands right after current', () {
      final queue = queueOf(['a', 'b', 'c', 'd'], current: 1).moveToNext(3);
      expect(ids(queue), ['a', 'b', 'd', 'c']);
      expect(current(queue), 'b');
    });

    test('a played track lands right after current and stays behind it', () {
      final queue = queueOf(['a', 'b', 'c', 'd'], current: 2).moveToNext(0);
      expect(ids(queue), ['b', 'c', 'a', 'd']);
      expect(current(queue), 'c');
      expect(queue.currentIndex, 1);
    });

    test('the current track and the track right after it stay put', () {
      final queue = queueOf(['a', 'b', 'c'], current: 1);
      expect(ids(queue.moveToNext(1)), ['a', 'b', 'c']);
      expect(ids(queue.moveToNext(2)), ['a', 'b', 'c']);
    });
  });

  group('remove', () {
    test('removing another track keeps current', () {
      final queue = queueOf(['a', 'b', 'c'], current: 2).remove(0);
      expect(ids(queue), ['b', 'c']);
      expect(current(queue), 'c');
    });

    test('removing the current track makes the next one current', () {
      final queue = queueOf(['a', 'b', 'c'], current: 1).remove(1);
      expect(ids(queue), ['a', 'c']);
      expect(current(queue), 'c');
    });

    test('removing the current last track steps back to the one before it', () {
      final before = queueOf(['a', 'b', 'c'], current: 2);
      expect(before.stepsBackOnRemove(2), isTrue);
      final queue = before.remove(2);
      expect(ids(queue), ['a', 'b']);
      expect(current(queue), 'b');
      expect(queue.hasNext, isFalse);
      expect(queue.hasPrevious, isTrue);
    });

    test('only that case steps back', () {
      final middle = queueOf(['a', 'b', 'c'], current: 1);
      expect(
        [for (var i = 0; i < 3; i++) middle.stepsBackOnRemove(i)],
        [false, false, false],
      );
      final last = queueOf(['a', 'b'], current: 1);
      expect(last.stepsBackOnRemove(0), isFalse);
      // 列表循環繞回第一首接著播；只有一首時佇列就空了。
      expect(last.withRepeat(Repeat.all).stepsBackOnRemove(1), isFalse);
      expect(queueOf(['a']).stepsBackOnRemove(0), isFalse);
    });

    test('a queue that is not empty always has a current track', () {
      var queue = queueOf(['a', 'b', 'c', 'd'], current: 3).shuffle(Random(1));
      while (!queue.isEmpty) {
        expect(queue.current, isNotNull, reason: '$queue');
        queue = queue.remove(queue.currentIndex!);
      }
      expect(queue.current, isNull);
    });

    test('removing the only track empties the queue', () {
      final queue = queueOf(['a']).remove(0);
      expect(queue.isEmpty, isTrue);
      expect(queue.current, isNull);
    });
  });

  test('clear empties the queue', () {
    final queue = queueOf(['a', 'b'], current: 1).clear();
    expect(queue.isEmpty, isTrue);
    expect(queue.current, isNull);
  });

  test('entries cannot be changed from outside', () {
    final queue = queueOf(['a']);
    expect(
      () => queue.entries.add(queue.entries.first),
      throwsUnsupportedError,
    );
  });

  group('restore', () {
    QueueEntry entry(int id) => QueueEntry(id, track('t$id'));

    Queue restore({
      List<int> ids = const [0, 1],
      int? current = 0,
      int next = 2,
      List<int>? originalOrder,
    }) => Queue.restore(
      entries: [for (final id in ids) entry(id)],
      currentEntryId: current,
      nextEntryId: next,
      repeat: Repeat.off,
      originalOrder: originalOrder,
    );

    test('rejects saved entries that share an id', () {
      expect(() => restore(ids: [0, 0]), throwsFormatException);
    });

    test('saved without a current track, as older versions did, stops at the '
        'last one', () {
      expect(restore(current: null).currentIndex, 1);
      expect(restore(ids: const [], current: null).currentIndex, isNull);
    });

    test('rejects a current entry that is not in the queue', () {
      expect(() => restore(current: 5), throwsFormatException);
    });

    test('rejects an entry id that the next added entry would reuse', () {
      expect(() => restore(next: 1), throwsFormatException);
    });

    test('rejects an original order with entries that are not in the '
        'queue or appear twice', () {
      expect(() => restore(originalOrder: [0, 7]), throwsFormatException);
      expect(() => restore(originalOrder: [0, 0]), throwsFormatException);
    });
  });

  // 開關隨機夾在任意操作之間，整個順序對照 [_Model]：它不記「接著要播哪一
  // 首」，而是在原順序裡放一個記號。
  test('random operations, shuffle included, match a simple model', () {
    for (var seed = 0; seed < 3000; seed++) {
      final random = Random(seed);
      var queue = queueOf(['0', '1', '2', '3', '4', '5']);
      final model = _Model([for (final entry in queue.entries) entry.id]);
      // 臨時播放中：目前那首還沒播。
      var temporary = false;
      var nextName = 6;
      final history = <String>[];
      for (var step = 0; step < 40; step++) {
        final size = queue.entries.length;
        final operation = random.nextInt(11);
        final at = size == 0 ? 0 : random.nextInt(size);
        final to = size == 0 ? 0 : random.nextInt(size);
        switch (operation) {
          case 0:
            final id = queue.nextEntryId;
            queue = queue.add([track('${nextName++}')]);
            model.add(id);
          case 1:
            final first = queue.nextEntryId;
            queue = queue.playNext([
              track('${nextName++}'),
              track('${nextName++}'),
            ], currentIsUpNext: temporary);
            model.playNext([first, first + 1], temporary);
          case 2 when size > 0:
            // 畫面上拖得到的：目前那首（臨時播放時）與它後面的，或播過的之間。
            final current = queue.currentIndex!;
            final first = temporary ? current : current + 1;
            if (first >= size) continue;
            final from = first + random.nextInt(size - first);
            final target = first + random.nextInt(size - first);
            queue = queue.move(from, target, currentIsUpNext: temporary);
            model.move(from, target, temporary);
          case 3 when size > 0:
            queue = queue.moveToNext(at, currentIsUpNext: temporary);
            model.moveToNext(at, temporary);
          case 4 when size > 0:
            // 移除目前那首而後面沒有歌、或列表循環繞回的規則另外測。
            if (at == queue.currentIndex && at == size - 1) continue;
            queue = queue.remove(at);
            model.remove(at);
          case 5 when size > 0:
            temporary = false;
            queue = queue.jumpTo(to);
            model.jumpTo(to);
          case 6 when queue.hasNext:
            temporary = false;
            queue = queue.next()!;
            model.jumpTo(model.current! + 1);
          case 7:
            temporary = queue.current != null && !temporary;
          case 8:
            if (queue.shuffled) {
              queue = queue.unshuffle();
              model.unshuffle();
            } else {
              queue = queue.shuffle(random);
              model.shuffle([for (final entry in queue.entries) entry.id]);
            }
          case 9:
            // 存起來再讀回。
            queue = Queue.restore(
              entries: queue.entries,
              currentEntryId: queue.current?.id,
              nextEntryId: queue.nextEntryId,
              repeat: queue.repeat,
              originalOrder: queue.originalOrder,
              resumeBefore: queue.resumeBefore,
            );
          default:
            continue;
        }
        history.add('$operation($at,$to,$temporary)');
        final reason = 'seed $seed: ${history.join(' ')}';
        expect(
          [for (final entry in queue.entries) entry.id],
          model.play,
          reason: reason,
        );
        expect(queue.currentIndex, model.current, reason: reason);
      }
    }
  });
}

/// 佇列在隨機下該有的樣子，照規則直接寫：[play] 是播放順序；隨機時
/// [original] 是原順序，裡面的 `null` 是記號，臨時播放中把歌排到還沒播的歌
/// 前面時，放在那首前面。拖過、插進來的不在 [original] 裡。
class _Model {
  _Model(this.play) : current = 0;

  List<int> play;
  int? current;
  List<int?>? original;

  bool _pinned(int id) => original != null && !original!.contains(id);

  /// 播到原順序裡的歌，記號就沒用了。
  void _settle() {
    if (current == null || !_pinned(play[current!])) original?.remove(null);
  }

  void add(int id) {
    play.add(id);
    current ??= play.length - 1;
    original?.add(id);
    _settle();
  }

  void playNext(List<int> ids, bool upNext) {
    final at = current;
    if (at == null) {
      current = play.length;
      play.addAll(ids);
    } else if (!upNext) {
      play.insertAll(at + 1, ids);
    } else {
      final was = play[at];
      play.insertAll(at, ids);
      _mark(was);
    }
    _settle();
  }

  void move(int from, int to, bool upNext) {
    final index = current!;
    final was = play[index];
    final id = play.removeAt(from);
    play.insert(to, id);
    final wasPinned = _pinned(was);
    if (upNext && !wasPinned) original?.insert(original!.indexOf(was), null);
    if (upNext || id != was) original?.remove(id);
    if (!upNext) current = play.indexOf(was);
    _settle();
  }

  /// 在原順序的 [was] 前面放記號。
  void _mark(int was) {
    if (original != null && !_pinned(was)) {
      original!
        ..remove(null)
        ..insert(original!.indexOf(was), null);
    }
  }

  void moveToNext(int index, bool upNext) {
    final at = current!;
    if (index == at) return;
    if (!upNext) {
      final to = index > at ? at + 1 : at;
      if (index != to) move(index, to, false);
    } else if (index > at) {
      move(index, at, true);
    } else {
      final was = play[at];
      final id = play.removeAt(index);
      play.insert(at - 1, id);
      current = at - 1;
      _mark(was);
      original?.remove(id);
      _settle();
    }
  }

  void remove(int index) {
    final id = play.removeAt(index);
    original?.remove(id);
    if (play.isEmpty) {
      current = null;
    } else if (index < current!) {
      current = current! - 1;
    }
    _settle();
  }

  void jumpTo(int index) {
    current = index;
    _settle();
  }

  void shuffle(List<int> order) {
    original = [...play];
    play = order;
    current = current == null ? null : 0;
  }

  void unshuffle() {
    final kept = original!;
    final restored = kept.nonNulls.toList();
    final pinned = play.where(_pinned).toList();
    final now = current == null ? null : play[current!];
    final mark = kept.indexOf(null);
    // 記號後面的那首（沒有就是最後面）還沒播到。
    final waiting = mark < 0 ? null : kept.skip(mark + 1).firstOrNull;
    final ahead =
        mark >= 0 && (waiting == null || play.indexOf(waiting) > current!);
    if (now == null) {
      restored.addAll(pinned);
    } else if (_pinned(now) && ahead) {
      restored.insertAll(
        waiting == null ? restored.length : restored.indexOf(waiting),
        pinned,
      );
    } else if (_pinned(now)) {
      final before = play.take(current!).where((id) => !_pinned(id));
      restored.insertAll(
        before.isEmpty ? 0 : restored.indexOf(before.last) + 1,
        pinned,
      );
    } else {
      final at = restored.indexOf(now);
      restored
        ..insertAll(at + 1, play.skip(current! + 1).where(_pinned))
        ..insertAll(at, play.take(current!).where(_pinned));
    }
    play = restored;
    current = now == null ? null : restored.indexOf(now);
    original = null;
  }
}
