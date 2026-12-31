import 'dart:async' show unawaited;
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/data/remote_playlist_store.dart';
import 'package:fmp/data/database.dart';
import 'package:drift/native.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/mix/mix.dart';
import 'package:fmp/mix/mix_pool.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';

import '../playback/combinations/fakes.dart' show FakeHost, Outside, SilentLog;
import '../support/fake_audio_backend.dart';
import '../support/fake_charts.dart';
import '../support/fake_network.dart';

/// 隨心聽接上佇列與播放：按播放、換一首、補歌、重開。音源、音訊後端與存檔都是假的。
void main() {
  var now = DateTime(2026, 12, 31, 12);
  late FakeHost host;
  late FakeAudioBackend backend;
  late FakeCharts charts;
  late _Recommendations recommendations;
  late _Pages pages;
  late _Settings settings;
  late List<({Track track, DateTime at})> heard;
  late ProviderContainer container;

  Track song(String id, {String source = 'tube', TrackAccess? access}) => Track(
    ref: TrackRef(pluginId: source, trackId: id),
    title: id,
    author: 'A',
    duration: const Duration(minutes: 3),
    access: access,
  );
  List<Track> songs(String prefix, int n, {String source = 'tube'}) => [
    for (var i = 0; i < n; i++) song('$prefix$i', source: source),
  ];
  ChartsState chartsOf(
    Map<String, List<Track>> bySource, {
    bool loading = false,
  }) => ChartsState(
    charts: [
      for (final MapEntry(key: id, value: tracks) in bySource.entries)
        chartOf(
          host.plugins.firstWhere((p) => p.manifest.id == id).manifest,
          tracks,
          at: now,
          loading: loading,
        ),
    ],
  );

  ProviderContainer open({SavedQueue? saved, RemotePlaylistStore? playlists}) =>
      ProviderContainer(
        overrides: [
          logProvider.overrideWithValue(SilentLog()),
          pluginHostProvider.overrideWith((_) => host),
          networkCheckProvider.overrideWithValue(FakeNetwork()),
          audioBackendProvider.overrideWithValue(backend),
          queueRandomProvider.overrideWithValue(Random(1)),
          mixRandomProvider.overrideWithValue(Random(5)),
          mixClockProvider.overrideWithValue(() => now),
          chartsProvider.overrideWith(() => charts),
          recommendationsProvider.overrideWith(() => recommendations),
          playlistPagesProvider.overrideWith(
            (ref) => pages = _Pages(ref, pages),
          ),
          playHistoryStoreProvider.overrideWithValue(_History(heard)),
          settingsStoreProvider.overrideWithValue(settings),
          remotePlaylistStoreProvider.overrideWithValue(playlists),
          savedSettingsProvider.overrideWithValue({...settings.saved}),
          savedQueueProvider.overrideWithValue(saved),
        ],
        retry: (_, _) => null,
      );

  setUp(() {
    host = FakeHost(Outside(), () => now, (_) {});
    backend = FakeAudioBackend();
    charts = FakeCharts(chartsOf({'tube': songs('c', 60)}));
    recommendations = _Recommendations(host);
    pages = _Pages(null, null);
    settings = _Settings();
    heard = [];
    container = open();
  });
  tearDown(() => container.dispose());

  Future<void> settle() async {
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// 等假的音源回答（300 毫秒）、出聲。
  Future<void> sounds() async {
    for (var i = 0; i < 100; i++) {
      final status = container.read(playbackProvider)?.status;
      if (status == PlaybackStatus.playing || status == PlaybackStatus.failed) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await settle();
  }

  Future<void> showHome([String? source]) async {
    container.listen(mixProvider, (_, _) {});
    container.read(mixProvider.notifier).show(source);
    await settle();
  }

  MixController mix() => container.read(mixProvider.notifier);
  QueueController queue() => container.read(queueProvider.notifier);
  Queue q() => container.read(queueProvider);
  List<String> card([String? source]) => [
    for (final t in container.read(mixCardProvider(source))!.tracks)
      t.ref.trackId,
  ];
  String? playing() => container.read(playbackProvider)?.track.ref.trackId;
  int ahead() => q().entries.length - 1 - q().currentIndex!;
  Object? source() => container.read(playingSourceProvider);

  test(
    'play starts with the song on the card, in the order it shows',
    () async {
      await showHome();
      final shown = card();
      expect(shown, hasLength(3));
      mix().playOrPause(null);
      expect(playing(), shown.first);
      expect(source(), const Mix(null));
      expect(q().entries, hasLength(mixBatch));
      expect(card(), shown);
      await settle();
      expect(card(), shown);
    },
  );

  test('playing again pauses, and again resumes', () async {
    await showHome();
    mix().playOrPause(null);
    await sounds();
    mix().playOrPause(null);
    expect(container.read(playbackProvider)!.playing, isFalse);
    mix().playOrPause(null);
    expect(container.read(playbackProvider)!.playing, isTrue);
  });

  test('it never runs out: more is added before the end, without repeats '
      'while there are others', () async {
    await showHome();
    mix().playOrPause(null);
    for (var i = 0; i < 45; i++) {
      unawaited(queue().next());
      await settle();
      expect(ahead(), greaterThanOrEqualTo(mixLowWater), reason: 'song $i');
    }
    final played = q().entries.take(q().currentIndex! + 1);
    expect({for (final e in played) e.track.ref}, hasLength(46));
  });

  test('with the whole queue repeating it still goes on, not back', () async {
    await showHome();
    queue().cycleRepeat();
    expect(q().repeat, Repeat.all);
    mix().playOrPause(null);
    for (var i = 0; i < 30; i++) {
      unawaited(queue().next());
      await settle();
      expect(q().currentIndex, i + 1);
    }
  });

  group('another song', () {
    test('before playing: the card moves on without a sound', () async {
      await showHome();
      final shown = card();
      mix().skip(null);
      await settle();
      expect(card().take(2), shown.skip(1));
      expect(card(), hasLength(3));
      expect(card(), isNot(contains(shown.first)));
      expect(playing(), isNull);
    });

    test('while it plays: the sound moves on too', () async {
      await showHome();
      mix().playOrPause(null);
      await sounds();
      final shown = card();
      mix().skip(null);
      expect(playing(), shown[1]);
      expect(card().first, shown[1]);
      expect(container.read(playbackProvider)!.playing, isTrue);
    });

    test('while it is paused: no sound', () async {
      await showHome();
      mix().playOrPause(null);
      await sounds();
      await container.read(playbackProvider.notifier).pause();
      final shown = card();
      mix().skip(null);
      await settle();
      expect(card().first, shown[1]);
      expect(container.read(playbackProvider)!.playing, isFalse);
    });

    test('while something else plays: only the card moves', () async {
      await showHome();
      mix().playOrPause(null);
      await sounds();
      await queue().playTemporarily(song('other'));
      final shown = card();
      mix().skip(null);
      await settle();
      expect(playing(), 'other');
      expect(card().first, shown[1]);
    });

    test('with one song repeating it still moves on', () async {
      await showHome();
      queue()
        ..cycleRepeat()
        ..cycleRepeat();
      expect(q().repeat, Repeat.one);
      mix().playOrPause(null);
      await sounds();
      final shown = card();
      mix().skip(null);
      expect(playing(), shown[1]);
    });
  });

  group('only one song to pick', () {
    setUp(
      () => charts.show(
        chartsOf({
          'tube': [song('only')],
        }),
      ),
    );

    for (final (what, set) in [
      ('', (QueueController _) {}),
      (' with shuffle', (QueueController q) => q.toggleShuffle()),
      (' with the queue repeating', (QueueController q) => q.cycleRepeat()),
    ]) {
      test('it plays again and there is nothing to change to$what', () async {
        await showHome();
        expect(card(), ['only']);
        expect(container.read(mixCardProvider(null))!.canSkip, isFalse);
        mix().playOrPause(null);
        set(queue());
        for (var i = 0; i < 5; i++) {
          await sounds();
          expect(playing(), 'only');
          expect(ahead(), 1);
          final before = q().current!.id;
          backend.emit(
            backend.state.copyWith(
              status: AudioBackendStatus.completed,
              playing: false,
            ),
          );
          await settle();
          expect(q().current!.id, isNot(before));
        }
        expect(card(), ['only']);
      });
    }

    test('it repeats itself with one song repeating', () async {
      await showHome();
      mix().playOrPause(null);
      queue()
        ..cycleRepeat()
        ..cycleRepeat();
      await sounds();
      final entry = q().current!.id;
      backend.emit(
        backend.state.copyWith(
          status: AudioBackendStatus.completed,
          playing: false,
        ),
      );
      await sounds();
      expect(q().current!.id, entry);
      expect(q().entries, hasLength(2));
      expect(container.read(playbackProvider)!.playing, isTrue);
    });
  });

  group('with the queue', () {
    test('songs the user adds play after what is lined up, and later songs '
        'come after them', () async {
      await showHome();
      mix().playOrPause(null);
      await queue().add([song('mine')]);
      await queue().playNext([song('next')]);
      expect(q().entries[1].track.title, 'next');
      while (q().entries.length < 30) {
        unawaited(queue().next());
        await settle();
      }
      expect(q().entries[mixBatch + 1].track.title, 'mine');
      expect(q().entries, hasLength(greaterThan(mixBatch + 2)));
    });

    group('while the user\'s own songs play the card stays', () {
      /// 之後每一次更新，大卡都不是「沒有歌」的樣子。
      List<int> watchCard() {
        final empty = <int>[];
        var changes = 0;
        container.listen(mixCardProvider(null), (_, card) {
          changes++;
          if (card != null && card.tracks.isEmpty) empty.add(changes);
        });
        return empty;
      }

      bool mixAhead() {
        final source = container.read(queueSourceProvider)!;
        return q().entries
            .skip(q().currentIndex! + 1)
            .any((e) => source.entries.contains(e.id));
      }

      test('playing on through them', () async {
        await showHome();
        mix().playOrPause(null);
        await queue().add(songs('mine', 12));
        final empty = watchCard();
        for (var i = 0; i < mixBatch + 12; i++) {
          unawaited(queue().next());
          await settle();
          expect(card(), isNotEmpty, reason: 'song $i');
          expect(mixAhead(), isTrue, reason: 'song $i');
        }
        expect(empty, isEmpty);
      });

      test('jumping to one of them', () async {
        await showHome();
        mix().playOrPause(null);
        await queue().add(songs('mine', 12));
        final empty = watchCard();
        unawaited(queue().playAt(mixBatch + 2));
        await settle();
        expect(playing(), 'mine2');
        expect(card(), isNotEmpty);
        expect(empty, isEmpty);
        final shown = card().first;
        mix().playOrPause(null);
        expect(playing(), shown);
      });

      test('when they are all there is to pick', () async {
        final few = songs('c', 4);
        charts.show(chartsOf({'tube': few}));
        await showHome();
        mix().playOrPause(null);
        final empty = watchCard();
        await queue().add([...few, ...few]);
        unawaited(queue().playAt(q().entries.length - 8));
        await settle();
        expect(card(), isNotEmpty);
        expect(mixAhead(), isTrue);
        expect(empty, isEmpty);
      });
    });

    test('after another song it comes back, and play goes on where it was, '
        'without a new queue', () async {
      await showHome();
      mix().playOrPause(null);
      await sounds();
      final entries = q().entries;
      await queue().playTemporarily(song('other'));
      expect(source(), isNull);
      mix().playOrPause(null);
      expect(playing(), card().first);
      expect(source(), const Mix(null));
      expect(q().entries, same(entries));
    });

    test(
      'while the user\'s own song plays, play goes to the next of the mix',
      () async {
        await showHome();
        mix().playOrPause(null);
        await queue().playNext([song('mine')]);
        unawaited(queue().next());
        expect(playing(), 'mine');
        final shown = card();
        mix().playOrPause(null);
        expect(playing(), shown.first);
        expect(q().currentIndex, 2);
      },
    );

    test('clearing ends it; the card has new songs', () async {
      await showHome();
      mix().playOrPause(null);
      final before = card();
      await queue().clear();
      await settle();
      expect(q().isEmpty, isTrue);
      expect(card(), hasLength(3));
      expect(
        card().toSet().intersection(before.toSet()),
        hasLength(lessThan(3)),
      );
      expect(settings.saved['playback.mix'], '');
    });

    test('playing a list ends it: nothing is added any more', () async {
      await showHome();
      mix().playOrPause(null);
      queue().playSource('list')
        ..start(songs('l', 2))
        ..finish();
      await settle();
      expect(q().entries, hasLength(2));
    });
  });

  test(
    'another source only has its own songs, and the one playing goes on',
    () async {
      charts.show(
        chartsOf({
          'tube': songs('t', 30),
          'bili': songs('b', 30, source: 'bili'),
        }),
      );
      await showHome();
      mix().playOrPause(null);
      await sounds();
      final before = playing();
      await showHome('bili');
      expect(card('bili'), everyElement(startsWith('b')));
      expect(playing(), before);
      expect(source(), const Mix(null));
      mix().playOrPause('bili');
      expect(playing(), startsWith('b'));
      for (final entry in q().entries) {
        expect(entry.track.ref.pluginId, 'bili');
      }
    },
  );

  group('songs that cannot be played', () {
    PlaybackFailure failure(Track track, AppError error) => PlaybackFailure(
      PlaybackState(track: track, status: PlaybackStatus.failed, error: error),
      FailureOutcome.skipped,
      streak: 1,
    );

    for (final (error, gone) in [
      (const Unavailable(UnavailableReason.membershipRequired), true),
      (const NotFound(), true),
      (const NetworkError(), false),
      (const RateLimited(), false),
      (const SourceBlocked(), false),
    ]) {
      test(
        '$error: ${gone ? 'never picked again' : 'not its fault'}',
        () async {
          charts.show(chartsOf({'tube': songs('c', 3)}));
          await showHome();
          expect(card(), hasLength(3));
          final first = song(card().first);
          container
              .read(playbackFailureProvider.notifier)
              .set(failure(first, error));
          await settle();
          expect(card(), hasLength(gone ? 2 : 3));
          expect(card().contains(first.title), !gone);
        },
      );
    }
  });

  test(
    'nothing to pick: the card is empty; still reading: not known',
    () async {
      charts.show(chartsOf({'tube': const []}, loading: true));
      await showHome();
      expect(container.read(mixCardProvider(null)), isNull);
      charts.show(chartsOf({'tube': const []}));
      await settle();
      expect(card(), isEmpty);
      charts.show(chartsOf({'tube': songs('c', 5)}));
      await settle();
      expect(card(), hasLength(3));
    },
  );

  group('recommended playlists', () {
    test(
      'with charts in hand none is read to show the card or to start',
      () async {
        recommendations.offer(3);
        await showHome();
        mix().playOrPause(null);
        await settle();
        expect(pages.asked, isEmpty);
      },
    );

    test('adding songs reads one, and the next ones use it', () async {
      recommendations.offer(3);
      pages.tracks = songs('p', 40);
      await showHome();
      mix().playOrPause(null);
      while (q().entries.length <= mixBatch) {
        unawaited(queue().next());
        await settle();
      }
      expect(pages.asked, hasLength(1));
      while (q().entries.length <= 2 * mixBatch) {
        unawaited(queue().next());
        await settle();
      }
      expect(pages.asked, hasLength(1));
      expect(
        q().entries.skip(2 * mixBatch).map((e) => e.track.title),
        contains(startsWith('p')),
      );
    });

    test('with nothing else one is read for the card', () async {
      charts.show(const ChartsState());
      recommendations.offer(3);
      pages.tracks = songs('p', 40);
      await showHome();
      expect(pages.asked, hasLength(1));
      expect(card(), everyElement(startsWith('p')));
    });

    test('a chart not offered here: neither waited for nor picked from, the '
        'playlists are enough', () async {
      final manifest = host.plugins
          .firstWhere((p) => p.manifest.id == 'tube')
          .manifest;
      charts.show(
        ChartsState(
          charts: [
            chartOf(manifest, const [], at: now, notHere: true, loading: true),
          ],
        ),
      );
      // 官方頻道列的沒有首數（`RemotePlaylist.trackCount`）。
      recommendations.offer(3);
      pages.tracks = songs('p', 40);
      await showHome('tube');
      expect(card('tube'), hasLength(3));
      expect(card('tube'), everyElement(startsWith('p')));
      mix().playOrPause('tube');
      expect(playing(), startsWith('p'));
      expect(q().entries, hasLength(mixBatch));
    });

    for (final (what, set) in [
      ('one that cannot be read', (_Pages p) => p.error = const NetworkError()),
      (
        'one without a song to hear',
        (_Pages p) => p.tracks = [song('m', access: TrackAccess.membership)],
      ),
    ]) {
      test('$what: no other is tried right away', () async {
        charts.show(const ChartsState());
        recommendations.offer(5);
        set(pages);
        await showHome();
        expect(card(), isEmpty);
        for (var i = 0; i < 5; i++) {
          charts.show(const ChartsState());
          await settle();
        }
        expect(pages.asked, hasLength(1));
      });
    }
  });

  group('opened again', () {
    Future<void> reopen({SavedQueue? saved}) async {
      final queue = saved ?? SavedQueue(q(), Duration.zero);
      container.dispose();
      backend = FakeAudioBackend();
      charts = FakeCharts(chartsOf({'tube': songs('c', 60)}));
      recommendations = _Recommendations(host);
      container = open(saved: queue);
      await showHome();
    }

    test('it goes on from the same song and still adds more', () async {
      await showHome();
      mix().playOrPause(null);
      for (var i = 0; i < 4; i++) {
        unawaited(queue().next());
        await settle();
      }
      await sounds();
      final shown = card();
      final entries = q().entries;
      await reopen();
      expect(card(), shown);
      expect(playing(), shown.first);
      expect(container.read(playbackProvider)!.playing, isFalse);
      mix().playOrPause(null);
      await sounds();
      expect(source(), const Mix(null));
      expect(q().entries, entries);
      for (var i = 0; i < 25; i++) {
        unawaited(queue().next());
        await settle();
      }
      expect(ahead(), greaterThanOrEqualTo(mixLowWater));
    });

    for (final raw in [
      'nonsense',
      '{"source":3,"entries":[0]}',
      '{"source":null,"entries":["a"]}',
      '{"source":null,"entries":[991,992]}',
    ]) {
      test('$raw: an ordinary queue, no error', () async {
        settings.saved['playback.mix'] = raw;
        await reopen(
          saved: SavedQueue(Queue.empty.add(songs('x', 3)), Duration.zero),
        );
        expect(source(), isNull);
        expect(card().first, startsWith('c'));
        unawaited(queue().next());
        await settle();
        expect(q().entries, hasLength(3));
      });
    }
  });

  test('listening on for weeks: the queue stays short, half of the songs are '
      'ones heard before', () async {
    // 兩個音源的榜各 100 首，每天換 10 首；每天聽 30 首，一直是同一個佇列。
    ChartsState day(int d) => chartsOf({
      for (final id in ['tube', 'bili'])
        id: [
          for (var i = 0; i < 100; i++) song('$id${d * 10 + i}', source: id),
        ],
    });
    charts.show(day(0));
    heard = [
      for (final (i, track) in songs('h', 200).indexed)
        (track: track, at: now.subtract(Duration(days: 3, hours: i))),
    ];
    container.dispose();
    container = open();
    await showHome();
    mix().playOrPause(null);
    await settle();
    final everHeard = {for (final h in heard) h.track.ref};
    TrackRef? last;
    for (var d = 0; d < 20; d++) {
      charts.show(day(d));
      var before = 0;
      for (var i = 0; i < 30; i++) {
        final track = q().current!.track;
        expect(track.ref, isNot(last));
        last = track.ref;
        if (!everHeard.add(track.ref)) before++;
        container.read(playHistoryProvider.notifier).record(track);
        now = now.add(const Duration(minutes: 4));
        unawaited(queue().next());
        await settle();
        expect(
          q().entries.length,
          lessThanOrEqualTo(mixKeepPlayed + mixBatch + mixLowWater + 1),
          reason: 'day $d',
        );
      }
      expect(before, inInclusiveRange(8, 22), reason: 'day $d');
      now = now.add(const Duration(hours: 22));
    }
    // 存的也不會一直長。
    expect(container.read(savedMixProvider)!.entries, {
      for (final entry in q().entries) entry.id,
    });
  });

  group('songs played long ago leave the queue', () {
    Future<void> hear(int count) async {
      for (var i = 0; i < count; i++) {
        unawaited(queue().next());
        await settle();
      }
    }

    setUp(() => charts.show(chartsOf({'tube': songs('c', 300)})));

    test('the user\'s own stay, and so do the last ones, in order', () async {
      await showHome();
      mix().playOrPause(null);
      await queue().playNext([song('mine')]);
      final passed = <QueueEntry>[];
      for (var i = 0; i < 120; i++) {
        passed.add(q().current!);
        await hear(1);
      }
      final left = q().entries.take(q().currentIndex!).toList();
      expect(left.first.track.title, 'mine');
      expect(left.length, inInclusiveRange(mixKeepPlayed, 80));
      expect(left.skip(1), passed.skip(passed.length - left.length + 1));
    });

    test('what plays goes on, and previous goes back one', () async {
      await showHome();
      mix().playOrPause(null);
      var before = q();
      while (true) {
        before = q();
        await hear(1);
        if (q().entries.first != before.entries.first) break;
      }
      await sounds();
      expect(q().current, before.entries[before.currentIndex! + 1]);
      expect(playing(), q().current!.track.title);
      expect(q().currentIndex, mixKeepPlayed);
      unawaited(queue().previous());
      await sounds();
      expect(q().current, before.current);
      expect(playing(), before.current!.track.title);
    });

    test('opened again it goes on from the same song', () async {
      await showHome();
      mix().playOrPause(null);
      await hear(100);
      await sounds();
      final saved = SavedQueue(q(), Duration.zero);
      final ids = q().entries.map((e) => e.id).toSet();
      final current = q().current;
      container.dispose();
      backend = FakeAudioBackend();
      charts = FakeCharts(chartsOf({'tube': songs('c', 300)}));
      recommendations = _Recommendations(host);
      container = open(saved: saved);
      await showHome();
      expect(container.read(queueSourceProvider)!.entries, ids);
      expect(q().current, current);
      mix().playOrPause(null);
      await sounds();
      expect(q().current, current);
      await hear(100);
      expect(q().entries.length, lessThanOrEqualTo(mixKeepPlayed + 26));
    });

    test('shuffled: the same limit, and back in order nothing is lost '
        'or twice', () async {
      await showHome();
      mix().playOrPause(null);
      await hear(30);
      queue().toggleShuffle();
      await hear(150);
      expect(q().entries.length, lessThanOrEqualTo(mixKeepPlayed + 26));
      final current = q().current;
      final ids = q().entries.map((e) => e.id).toSet();
      queue().toggleShuffle();
      expect(q().current, current);
      expect(q().entries.map((e) => e.id).toSet(), ids);
      expect(q().entries, hasLength(ids.length));
      await hear(60);
      expect(ahead(), greaterThanOrEqualTo(mixLowWater));
      expect(q().entries.length, lessThanOrEqualTo(mixKeepPlayed + 26));
    });
  });

  test('songs a saved playlist says cannot be heard are not picked, heard '
      'before or on a chart', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final store = RemotePlaylistStore(database);
    await store.save(
      RemotePlaylistContents(
        playlist: const RemotePlaylist(
          ref: RemotePlaylistRef(pluginId: 'tube', playlistId: 'l'),
          title: 'L',
        ),
        tracks: [
          song('open'),
          song('locked', access: TrackAccess.membership),
          song('charted', access: TrackAccess.membership),
        ],
        unavailableCount: 0,
        stoppedEarly: false,
        fetchedAt: now,
      ),
      now,
    );
    heard = [
      (track: song('locked'), at: now.subtract(const Duration(days: 9))),
    ];
    charts.show(
      chartsOf({
        'tube': [song('charted')],
      }),
    );
    container.dispose();
    container = open(playlists: store);
    await showHome();
    for (
      var i = 0;
      i < 50 && container.read(mixCardProvider(null)) == null;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(card(), ['open']);
  });

  test('what was heard before is used too', () async {
    heard = [
      for (final (i, track) in songs('h', 60).indexed)
        (track: track, at: now.subtract(Duration(days: 3, hours: i))),
    ];
    container.dispose();
    container = open();
    await showHome();
    mix().playOrPause(null);
    final titles = q().entries.map((e) => e.track.title);
    expect(
      titles.where((t) => t.startsWith('h')).length,
      inInclusiveRange(9, 12),
    );
  });
}

class _Recommendations extends Recommendations {
  _Recommendations(this._host);

  final PluginHost _host;
  RecommendationsState _state = const RecommendationsState();

  void offer(int count) => _state = RecommendationsState(
    sources: [
      SourceRecommendations(
        manifest: _host.plugins
            .firstWhere((p) => p.manifest.id == 'tube')
            .manifest,
        recommended: RecommendedPlaylists(
          fetchedAt: DateTime(2026),
          playlists: [
            for (var i = 0; i < count; i++)
              RemotePlaylist(
                ref: RemotePlaylistRef(pluginId: 'tube', playlistId: 'r$i'),
                title: 'R$i',
              ),
          ],
        ),
      ),
    ],
  );

  @override
  RecommendationsState build() => _state;
}

class _Pages implements PlaylistPages {
  _Pages(Ref? _, _Pages? before)
    : tracks = before?.tracks ?? const [],
      error = before?.error,
      asked = before?.asked ?? [];

  List<Track> tracks;
  AppError? error;
  final List<RemotePlaylistRef> asked;

  @override
  Future<RemotePlaylistPage> read(
    RemotePlaylistRef playlist,
    String? token, {
    required bool byUser,
  }) async {
    expect(byUser, isFalse);
    asked.add(playlist);
    if (error case final error?) throw error;
    return RemotePlaylistPage(tracks: tracks);
  }
}

class _Settings implements SettingsStore {
  final saved = <String, String>{};

  @override
  Future<Map<String, String>> load() async => saved;

  @override
  Future<void> write(String key, String value) async => saved[key] = value;
}

class _History implements PlayHistoryStore {
  _History(this._heard);

  final List<({Track track, DateTime at})> _heard;

  @override
  int get keep => 10000;
  @override
  Future<List<({Track track, DateTime at})>> heard(int limit) async => _heard;
  @override
  Future<List<Track>> recent(int limit) async => const [];
  @override
  Future<void> record(Track track, DateTime at) async {}
  @override
  Future<void> clear() async {}
}
