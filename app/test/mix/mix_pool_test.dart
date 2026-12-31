import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/mix/mix_pool.dart';

void main() {
  final now = DateTime(2026, 12, 31, 12);

  Track song(
    String id, {
    String source = 'a',
    Duration? length = const Duration(minutes: 3),
    TrackAccess? access,
  }) => Track(
    ref: TrackRef(pluginId: source, trackId: id),
    title: id,
    author: 'A',
    duration: length,
    access: access,
  );
  List<Track> songs(String prefix, int n, {String source = 'a'}) => [
    for (var i = 0; i < n; i++) song('$prefix$i', source: source),
  ];

  /// 新到舊，每首隔 [every]，最近的在 [ago] 以前。
  List<Heard> heard(
    List<Track> tracks, {
    Duration ago = const Duration(days: 9),
    Duration every = const Duration(hours: 1),
  }) => [
    for (final (i, track) in tracks.indexed)
      (track: track, at: now.subtract(ago + every * i)),
  ];

  MixPool pool({
    List<Heard> heard = const [],
    List<Track> charts = const [],
    List<Track> playlists = const [],
    bool Function(Track)? allowed,
  }) => MixPool(
    heard: heard,
    charts: charts,
    playlists: playlists,
    allowed: allowed ?? (_) => true,
    now: now,
  );
  List<String> ids(Iterable<Track> tracks) => [
    for (final track in tracks) track.ref.trackId,
  ];
  int from(List<Track> tracks, String prefix) =>
      ids(tracks).where((id) => id.startsWith(prefix)).length;

  test('a batch is half heard before, a quarter charts, a quarter playlists, '
      'without repeats', () {
    final p = pool(
      heard: heard([...songs('latest', 30), ...songs('h', 60)]),
      charts: songs('c', 60),
      playlists: songs('p', 60),
    );
    for (var seed = 0; seed < 50; seed++) {
      final batch = p.pick(20, random: Random(seed));
      expect(ids(batch).toSet(), hasLength(20));
      expect(from(batch, 'h'), 10);
      expect(from(batch, 'c'), 5);
      expect(from(batch, 'p'), 5);
    }
  });

  test('sources have the same chance however long their charts are', () {
    final p = pool(
      charts: [
        ...songs('many', 200),
        ...songs('few', 20, source: 'b'),
      ],
    );
    var few = 0;
    for (var seed = 0; seed < 400; seed++) {
      few += from(p.pick(4, random: Random(seed)), 'few');
    }
    expect(few / 1600, closeTo(.5, .05));
  });

  test('a side without enough songs is made up by the other', () {
    final onlyNew = pool(charts: songs('c', 60));
    expect(from(onlyNew.pick(20, random: Random(1)), 'c'), 20);
    final onlyHeard = pool(
      heard: heard([...songs('latest', 30), ...songs('h', 60)]),
    );
    expect(from(onlyHeard.pick(20, random: Random(1)), 'h'), 20);
  });

  test('what was just heard waits: the latest 30, and the last 24 hours', () {
    final p = pool(
      heard: [
        // 40 首都在一天內。
        ...heard(
          songs('today', 40),
          ago: const Duration(minutes: 5),
          every: const Duration(minutes: 5),
        ),
        ...heard(songs('old', 25)),
      ],
      charts: [...songs('today', 40), ...songs('c', 5)],
    );
    final batch = p.pick(20, random: Random(3));
    expect(from(batch, 'today'), 0);
    // 不夠時才放寬，從最久沒聽的開始。
    final all = ids(p.pick(33, random: Random(3)));
    expect(all.sublist(30), ['today39', 'today38', 'today37']);
  });

  test('only songs from 1 to 10 minutes, or of unknown length', () {
    const second = Duration(seconds: 1);
    final p = pool(
      heard: heard([song('longHeard', length: const Duration(hours: 1))]),
      charts: [
        song('short', length: mixShortest - second),
        song('min', length: mixShortest),
        song('max', length: mixLongest),
        song('long', length: mixLongest + second),
        song('unknown', length: null),
        song('longHeard'),
      ],
    );
    expect(
      ids(p.pick(20, random: Random(1))),
      unorderedEquals(['min', 'max', 'unknown']),
    );
  });

  test('songs that cannot be heard now are out, heard before or not', () {
    final p = pool(
      heard: heard([song('locked'), song('fine')]),
      charts: [
        song('locked', access: TrackAccess.membership),
        song('bought', access: TrackAccess.purchase),
        song('open'),
      ],
      playlists: [
        song('gone', access: TrackAccess.unavailable),
        song('no'),
      ],
      allowed: (track) => track.ref.trackId != 'no',
    );
    expect(p.size, 2);
    expect(
      ids(p.pick(20, random: Random(1))),
      unorderedEquals(['open', 'fine']),
    );
  });

  test('skipped songs only come back when nothing else is left', () {
    final p = pool(charts: songs('c', 3));
    final skipped = {song('c1').ref};
    expect(
      ids(p.pick(20, random: Random(1), skipped: skipped)),
      unorderedEquals(['c0', 'c2']),
    );
    expect(
      ids(
        p.pick(
          20,
          random: Random(1),
          skipped: skipped,
          queued: {song('c0').ref, song('c2').ref},
        ),
      ),
      ['c1'],
    );
  });

  test('few songs take turns and never play twice in a row', () {
    for (var size = 2; size <= 8; size++) {
      final all = songs('c', size);
      var played = <Heard>[];
      final queue = <Track>[];
      for (var at = 0; at < 60; at++) {
        final p = pool(heard: played, charts: all);
        if (queue.length - at - 1 < p.lowWater(const {})) {
          queue.addAll(
            p.pick(
              mixBatch,
              random: Random(at),
              queued: {for (final track in queue.skip(at)) track.ref},
            ),
          );
        }
        expect(queue.length, greaterThan(at + 1), reason: '$size songs');
        expect(queue[at].ref, isNot(queue[at + 1].ref), reason: '$size songs');
        played = [(track: queue[at], at: now), ...played];
      }
      expect(ids(queue).toSet(), hasLength(size));
    }
  });

  test('fewer songs are lined up when there are few, not counting skipped '
      'ones', () {
    int lined(int size, {int skipped = 0}) =>
        pool(charts: songs('c', size))
            .lowWater({for (var i = 0; i < skipped; i++) song('c$i').ref});
    expect(
      [
        for (final n in [1, 2, 3, 6, 7, 50]) lined(n),
      ],
      [1, 1, 2, 5, 6, 6],
    );
    expect(lined(4, skipped: 2), 1);
  });

  test('the only song there is plays again', () {
    final only = song('only');
    final p = pool(charts: [only]);
    expect(p.lowWater(const {}), 1);
    expect(p.pick(20, random: Random(1), queued: {only.ref}), [only]);
    expect(pool().pick(20, random: Random(1)), isEmpty);
  });
}
