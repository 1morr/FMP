import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';

void main() {
  Track track(String id) => Track(
    ref: TrackRef(pluginId: 'songs', trackId: id),
    title: id,
    author: 'A',
  );
  final entries = Queue.empty.add([track('a'), track('b')]).entries;

  TemporaryPlay start(List<String> group, {TemporaryPlay? previous}) =>
      TemporaryPlay.start(
        [for (final id in group) track(id)],
        previous: previous,
        leaving: entries[1],
        position: const Duration(seconds: 90),
      );

  test('goes back playing unless told to stop at that place', () {
    final play = start(['x']);
    expect(play.stopsAt(entries[0]), isFalse);
    final stopping = play.stoppingAt(entries[0]);
    expect(stopping.stopsAt(entries[0]), isTrue);
    expect(stopping.stopsAt(entries[1]), isFalse);
    expect(stopping.track, play.track);
    expect(stopping.leftAt, play.leftAt);
    // 不影響原本那一份。
    expect(play.stopsAt(entries[0]), isFalse);
  });

  test('is kept while moving through the group and into another one', () {
    final stopping = start(['p1', 'p2', 'p3']).next!.stoppingAt(entries[0]);
    expect(stopping.next!.stopsAt(entries[0]), isTrue);
    expect(stopping.previous!.stopsAt(entries[0]), isTrue);
    expect(start(['y'], previous: stopping).stopsAt(entries[0]), isTrue);
  });

  test('a new temporary play from the queue knows nothing of the last', () {
    expect(start(['y']).stopsAt(entries[0]), isFalse);
  });
}
