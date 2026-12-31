import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_audio_backend.dart';
import '../support/fake_http.dart';
import '../support/fake_network.dart';
import '../support/fjs.dart';

/// 佇列接上播放（brief〈播放〉）：經 [queueProvider] 與 [playbackProvider]
/// 測，插件跑在真的引擎裡，音訊後端換成 [FakeAudioBackend]。零聯網。
void main() {
  late Directory logDir;
  late Log log;
  late PluginHost host;
  late FakeAudioBackend backend;
  late FakeNetwork network;
  late ProviderContainer container;

  Track track(String id) => Track(
    ref: TrackRef(pluginId: 'songs', trackId: id),
    title: id,
    author: 'A',
  );

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_queue_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: jsonEncode({
            'id': 'songs',
            'name': 'Songs',
            'version': '1.0.0',
            'capabilities': ['search', 'resolveStream'],
            'domains': ['api.example.com'],
            'mediaDomains': ['cdn.example.com'],
          }),
          code: '''
            export async function search() { return { tracks: [] }; }
            export async function resolveStream({ trackId, refused }) {
              if (trackId.startsWith('blocked') || refused) {
                throw new PluginError('source_blocked');
              }
              if (trackId.startsWith('gone')) {
                throw new PluginError('not_found');
              }
              if (trackId.startsWith('verify')) {
                throw new PluginError('verification_required');
              }
              return { url: 'https://cdn.example.com/' + trackId + '.m4a' };
            }
          ''',
        ),
      ],
      log: log,
      httpAdapter: FakeHttp((_) => const FakeResponse(404)),
    );
    backend = FakeAudioBackend();
    network = FakeNetwork();
    container = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => host),
        networkCheckProvider.overrideWithValue(network),
        audioBackendProvider.overrideWithValue(backend),
        queueRandomProvider.overrideWithValue(Random(1)),
      ],
      retry: (_, _) => null,
    );
  });
  tearDown(() async {
    container.dispose();
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  QueueController queue() => container.read(queueProvider.notifier);
  String? playing() => container.read(playbackProvider)?.track.ref.trackId;
  String? currentInQueue() =>
      container.read(queueProvider).current?.track.ref.trackId;
  PlaybackFailure? failure() => container.read(playbackFailureProvider);
  List<String> loaded() => [
    for (final stream in backend.loaded) stream.url.pathSegments.last,
  ];

  /// 等插件解析、後端開始播（真的引擎要真的時間）。
  Future<void> settle() async {
    for (var i = 0; i < 50; i++) {
      final status = container.read(playbackProvider)?.status;
      if (status != PlaybackStatus.resolving &&
          status != PlaybackStatus.loading) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  void finishCurrent() => backend.emit(
    backend.state.copyWith(
      status: AudioBackendStatus.completed,
      playing: false,
    ),
  );

  group('playing a whole list', () {
    List<Track> list(String ids) => [for (final id in ids.split('')) track(id)];
    String inQueue() =>
        container.read(queueProvider).entries.map((e) => e.track.title).join();
    Object? source() => container.read(playingSourceProvider);
    Object? starting() => container.read(startingSourceProvider);

    test(
      'replaces the queue, plays the first page, and the rest follows',
      () async {
        await queue().add(list('xy'));
        final fill = queue().playSource('L');
        expect(starting(), 'L');
        expect(playing(), 'x', reason: 'the old one plays on until then');
        expect(fill.start(list('ab')), isTrue);
        await settle();
        expect(playing(), 'a');
        fill.add(list('cd'));
        expect(inQueue(), 'abcd');
        expect(playing(), 'a');
        fill.finish();
        expect(source(), 'L');
        expect(container.read(queueProvider).shuffled, isFalse);
      },
    );

    test(
      'another song pressed before the first page: nothing changes',
      () async {
        final fill = queue().playSource('L');
        await queue().playTemporarily(track('t'));
        expect(starting(), isNull);
        expect(fill.start(list('ab')), isFalse);
        await settle();
        expect(playing(), 't');
        expect(inQueue(), '');
      },
    );

    for (final (what, act) in [
      ('pausing', (QueueController _, Playback p) => p.playPause()),
      ('next', (QueueController q, Playback _) => q.next()),
      ('previous', (QueueController q, Playback _) => q.previous()),
      (
        'picking from the queue',
        (QueueController q, Playback _) => q.playAt(1),
      ),
      ('clearing', (QueueController q, Playback _) => q.clear()),
      (
        'another list',
        (QueueController q, Playback _) async {
          q.playSource('M');
        },
      ),
    ]) {
      test('$what before the first page calls it off', () async {
        await queue().add(list('xyz'));
        final fill = queue().playSource('L');
        await act(queue(), container.read(playbackProvider.notifier));
        final before = (inQueue(), playing());
        expect(fill.live, isFalse);
        expect(fill.start(list('ab')), isFalse);
        fill
          ..add(list('cd'))
          ..finish();
        expect((inQueue(), playing()), before);
        expect(starting(), what == 'another list' ? 'M' : isNull);
      });
    }

    test('resuming before the first page keeps what was resumed', () async {
      await queue().add(list('xy'));
      await container.read(playbackProvider.notifier).pause();
      final fill = queue().playSource('L');
      await container.read(playbackProvider.notifier).resume();
      expect(fill.start(list('ab')), isFalse);
      expect(playing(), 'x');
    });

    test('while the rest is read, a paused song stays paused', () async {
      final fill = queue().playSource('L')..start(list('ab'));
      await settle();
      await container.read(playbackProvider.notifier).pause();
      fill.add(list('cd'));
      expect(container.read(playbackProvider)!.status, PlaybackStatus.paused);
      expect(inQueue(), 'abcd');
    });

    test('while the rest is read, a cleared queue stays empty', () async {
      final fill = queue().playSource('L')..start(list('ab'));
      await settle();
      await queue().clear();
      fill.add(list('cd'));
      expect(inQueue(), '');
      expect(container.read(playbackProvider), isNull);
      expect(source(), isNull);
    });

    test('removing every song ends it too', () async {
      final fill = queue().playSource('L')..start(list('a'));
      await settle();
      await queue().remove(0);
      fill.add(list('b'));
      expect(inQueue(), '');
    });

    test('while the rest is read, a temporary song plays on and then the '
        'list goes on', () async {
      final fill = queue().playSource('L')..start(list('ab'));
      await settle();
      await queue().playTemporarily(track('t'));
      expect(source(), isNull);
      fill.add(list('cd'));
      expect(playing(), 't');
      expect(inQueue(), 'abcd');
      finishCurrent();
      await settle();
      expect(playing(), 'a');
      expect(source(), 'L');
    });

    test('reaching the end before the next page waits for it', () async {
      final fill = queue().playSource('L')..start(list('a'));
      await settle();
      finishCurrent();
      await settle();
      expect(playing(), 'a');
      fill.add(list('bc'));
      await settle();
      expect(playing(), 'b');
    });

    test(
      'waiting at the end, the rest never comes: repeat goes round',
      () async {
        queue().cycleRepeat();
        final fill = queue().playSource('L')..start(list('ab'));
        await settle();
        await queue().playAt(1);
        finishCurrent();
        await settle();
        expect(playing(), 'b');
        fill.finish();
        await settle();
        expect(playing(), 'a');
      },
    );

    test(
      'waiting at the end, a song pressed meanwhile is left alone',
      () async {
        final fill = queue().playSource('L')..start(list('a'));
        await settle();
        finishCurrent();
        await queue().playTemporarily(track('t'));
        await settle();
        fill.add(list('b'));
        await settle();
        expect(playing(), 't');
      },
    );

    test('the last one read cannot be played: waits for the next page and goes '
        'on', () async {
      final fill = queue().playSource('L')..start([track('gone1')]);
      await settle();
      expect(playing(), 'gone1');
      expect(failure()!.outcome, FailureOutcome.waitingForMore);
      fill.add(list('bc'));
      await settle();
      expect(playing(), 'b');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
    });

    test('waiting after a failure, three in a row still stop', () async {
      final fill = queue().playSource('L')..start([track('gone1')]);
      await settle();
      fill.add([track('gone2')]);
      await settle();
      fill.add([track('gone3')]);
      await settle();
      expect(failure()!.outcome, FailureOutcome.stopped);
      fill.add(list('d'));
      await settle();
      expect(playing(), 'gone3');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.failed);
    });

    test('waiting after a failure, a song pressed meanwhile is left alone, '
        'and nothing more means it stays', () async {
      final fill = queue().playSource('L')..start([track('gone1')]);
      await settle();
      await queue().playTemporarily(track('t'));
      await settle();
      fill.add(list('b'));
      await settle();
      expect(playing(), 't');

      final other = queue().playSource('M')..start([track('gone1')]);
      await settle();
      other.finish();
      await settle();
      expect(playing(), 'gone1');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.failed);
    });

    test('another list that cannot be read leaves this one going', () async {
      final fill = queue().playSource('L')..start(list('ab'));
      await settle();
      final other = queue().playSource('M');
      expect((source(), starting()), ('L', 'M'));
      fill.add(list('cd'));
      other.finish();
      expect((source(), starting()), ('L', null));
      fill.add(list('ef'));
      expect(inQueue(), 'abcdef');
    });

    test('another list that starts takes over', () async {
      final fill = queue().playSource('L')..start(list('ab'));
      await settle();
      final other = queue().playSource('M')..start(list('xy'));
      fill.add(list('cd'));
      other.add(list('z'));
      expect(inQueue(), 'xyz');
      expect(source(), 'M');
    });

    test('shuffled, the whole list mixes, not only the first page', () async {
      final fill = queue().playSource('L')..start(list('abcd'), shuffle: true);
      await settle();
      final first = playing();
      fill
        ..add(list('efgh'))
        ..add(list('ijkl'))
        ..finish();
      expect(container.read(queueProvider).shuffled, isTrue);
      expect(currentInQueue(), first);
      expect(
        inQueue().substring(0, 4).split('').toSet(),
        isNot({...'abcd'.split('')}),
      );
      queue().toggleShuffle();
      expect(inQueue(), 'abcdefghijkl');
    });

    test('a song of the list pressed in the queue keeps reading', () async {
      final fill = queue().playSource('L')..start(list('abc'));
      await settle();
      await queue().playAt(2);
      fill.add(list('d'));
      expect(inQueue(), 'abcd');
      expect(source(), 'L');
      await queue().add([track('Z')]);
      await queue().playAt(4);
      expect(source(), isNull, reason: 'that one is not of the list');
    });
  });

  test(
    'adding to an empty queue starts playing the first added track',
    () async {
      await queue().add([track('a'), track('b')]);

      expect(playing(), 'a');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
      expect(loaded(), ['a.m4a']);
    },
  );

  test('adding while playing only queues the tracks', () async {
    await queue().add([track('a')]);
    await queue().add([track('b')]);
    await queue().playNext([track('c')]);

    expect(playing(), 'a');
    expect(loaded(), ['a.m4a']);
    expect(
      [
        for (final e in container.read(queueProvider).entries)
          e.track.ref.trackId,
      ],
      ['a', 'c', 'b'],
    );
  });

  test('a finished track moves on to the next one', () async {
    await queue().add([track('a'), track('b')]);

    finishCurrent();
    await settle();

    expect(currentInQueue(), 'b');
    expect(playing(), 'b');
    expect(loaded(), ['a.m4a', 'b.m4a']);
  });

  test('the last finished track stops there', () async {
    await queue().add([track('a')]);

    finishCurrent();
    await settle();

    expect(currentInQueue(), 'a');
    expect(container.read(playbackProvider)!.status, PlaybackStatus.completed);
    expect(loaded(), ['a.m4a']);
  });

  test('next and previous play the neighbouring tracks', () async {
    await queue().add([track('a'), track('b')]);

    await queue().next();
    expect(playing(), 'b');
    await queue().previous();
    expect(playing(), 'a');
    expect(loaded(), ['a.m4a', 'b.m4a', 'a.m4a']);
  });

  test('next on the last track does nothing', () async {
    await queue().add([track('a')]);

    await queue().next();
    expect(playing(), 'a');
    expect(loaded(), ['a.m4a']);
  });

  test('playAt plays the chosen entry', () async {
    await queue().add([track('a'), track('b'), track('c')]);

    await queue().playAt(2);
    expect(playing(), 'c');
  });

  test('moving tracks does not interrupt playback', () async {
    await queue().add([track('a'), track('b'), track('c')]);

    queue().move(2, 0);

    expect(playing(), 'a');
    expect(currentInQueue(), 'a');
    expect(loaded(), ['a.m4a']);
  });

  group('remove', () {
    test('removing the current track plays the next one', () async {
      await queue().add([track('a'), track('b')]);

      await queue().remove(0);

      expect(playing(), 'b');
      expect(loaded(), ['a.m4a', 'b.m4a']);
    });

    test('removing another track keeps playing', () async {
      await queue().add([track('a'), track('b')]);

      await queue().remove(1);

      expect(playing(), 'a');
      expect(loaded(), ['a.m4a']);
    });
  });

  /// 停在 [id]：是它、暫停、位置 0，沒有載入也沒有出聲。
  void expectParkedAt(String id, {required List<String> loads}) {
    final now = container.read(playbackProvider)!;
    expect(currentInQueue(), id);
    expect(now.track.ref.trackId, id);
    expect(now.status, PlaybackStatus.paused);
    expect(now.position, Duration.zero);
    expect(loaded(), loads);
    expect(backend.calls.last, isNot('play'));
  }

  group('移除正在播的、後面沒有歌', () {
    test('stops at the one before it: paused, at 0, silent; play starts it '
        'from the beginning', () async {
      await queue().add([track('a'), track('b')]);
      await queue().next();
      backend.emit(
        backend.state.copyWith(position: const Duration(seconds: 90)),
      );

      await queue().remove(1);
      expectParkedAt('a', loads: ['a.m4a', 'b.m4a']);

      await container.read(playbackProvider.notifier).playPause();
      await settle();
      expect(playing(), 'a');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
      expect(backend.calls.where((c) => c.startsWith('seek')), isEmpty);
    });

    test(
      'removing the only track empties the queue and stops playback',
      () async {
        await queue().add([track('a')]);
        await queue().remove(0);
        expect(container.read(playbackProvider), isNull);
        expect(container.read(queueProvider).isEmpty, isTrue);
        expect(backend.calls.last, 'pause');
      },
    );

    test('adding a track then only queues it', () async {
      await queue().add([track('a'), track('b')]);
      await queue().next();
      await queue().remove(1);

      await queue().add([track('c')]);
      expectParkedAt('a', loads: ['a.m4a', 'b.m4a']);

      await queue().next();
      expect(playing(), 'c');
    });

    for (final (how, back) in <(String, Future<void> Function())>[
      (
        'the temporary track finishes',
        () async {
          finishCurrent();
          await settle();
        },
      ),
      ('next', () => queue().next()),
      ('previous', () => queue().previous()),
    ]) {
      test(
        'during temporary play, going back by $how also stops there',
        () async {
          await queue().add([track('a'), track('b')]);
          await queue().next();
          await queue().playTemporarily(track('x'));
          await settle();

          await queue().remove(1);
          expect(playing(), 'x');
          await back();

          expectParkedAt('a', loads: ['a.m4a', 'b.m4a', 'x.m4a']);
          expect(container.read(temporaryPlayProvider), isNull);
        },
      );
    }

    test('during temporary play, choosing that track plays it', () async {
      await queue().add([track('a'), track('b')]);
      await queue().next();
      await queue().playTemporarily(track('x'));
      await settle();
      await queue().remove(1);

      await queue().playAt(0);
      await settle();
      expect(playing(), 'a');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);

      // 播過它以後再臨時播放，就照平常回來播它。
      await queue().playTemporarily(track('x'));
      await settle();
      await queue().next();
      await settle();
      expect(playing(), 'a');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
    });
  });

  /// 停在前一首之後按播放聽過了，它就是平常的目前那首：臨時播放完回到它、
  /// 從頭播，不再停住。
  group('停在前一首、按播放聽了一段之後臨時播放', () {
    void at(Duration position) =>
        backend.emit(backend.state.copyWith(position: position));
    Future<void> finish() async {
      finishCurrent();
      await settle();
    }

    final ways = <String, Future<void> Function()>{
      'previous': () => queue().previous(),
      'next': () => queue().next(),
      'finishing': finish,
    };

    /// 佇列 a、b 停在移除 b 之後的前一首（隨機時順序由打亂決定），回傳它。
    Future<String> park({
      required bool shuffled,
      required bool detoured,
    }) async {
      await queue().add([track('a'), track('b')]);
      if (shuffled) queue().toggleShuffle();
      await queue().next();
      final last = currentInQueue()!;
      final before = last == 'a' ? 'b' : 'a';
      if (detoured) {
        await queue().playTemporarily(track('w'));
        await settle();
      }
      await queue().remove(1);
      if (detoured) await finish();
      expect(currentInQueue(), before);
      expect(container.read(playbackProvider)!.status, PlaybackStatus.paused);
      return before;
    }

    for (final shuffled in [false, true]) {
      for (final detoured in [false, true]) {
        for (final MapEntry(key: how, value: back) in ways.entries) {
          test('${shuffled ? 'shuffled, ' : ''}'
              '${detoured ? 'removed during temporary play' : 'removed'}: '
              'going back by $how plays it from the beginning', () async {
            final id = await park(shuffled: shuffled, detoured: detoured);
            await container.read(playbackProvider.notifier).playPause();
            await settle();
            at(const Duration(seconds: 90));
            await queue().playTemporarily(track('x'));
            await settle();
            backend.calls.clear();

            await back();
            await settle();

            expect(playing(), id);
            expect(
              container.read(playbackProvider)!.status,
              PlaybackStatus.playing,
            );
            expect(backend.calls, contains('play'));
            expect(backend.calls.where((c) => c.startsWith('seek')), isEmpty);
          });
        }
      }
    }

    test('the track to go back to is preloaded again', () async {
      await park(shuffled: false, detoured: true);
      await container.read(playbackProvider.notifier).playPause();
      await settle();
      await queue().playTemporarily(track('x'));
      await settle();
      for (var i = 0; i < 50 && backend.preloaded == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(backend.preloaded?.url.pathSegments.last, 'a.m4a');
    });
  });

  group('臨時播放中移除要回去的那首、退到前一首', () {
    Future<void> detour(List<String> ids) async {
      await queue().add([for (final id in ids) track(id)]);
      await queue().playAt(ids.length - 1);
      await queue().playTemporarily(track('x'));
      await settle();
    }

    test('removing twice stops at the one before both', () async {
      await detour(['a', 'b', 'c']);
      await queue().remove(2);
      await queue().remove(1);
      await queue().next();
      expectParkedAt('a', loads: ['a.m4a', 'c.m4a', 'x.m4a']);
    });

    test('another temporary track before the first one ended still stops '
        'there', () async {
      await detour(['a', 'b']);
      await queue().remove(1);
      await queue().playTemporarily(track('y'));
      await settle();
      finishCurrent();
      await settle();
      expectParkedAt('a', loads: ['a.m4a', 'b.m4a', 'x.m4a', 'y.m4a']);
    });

    test('through a group of parts too', () async {
      await detour(['a', 'b']);
      await queue().remove(1);
      await queue().playGroupTemporarily([track('p1'), track('p2')]);
      await settle();
      await queue().next();
      await settle();
      expect(playing(), 'p2');
      await queue().next();
      expect(currentInQueue(), 'a');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.paused);
    });

    test(
      'a track queued behind it and then moved up to plays as usual',
      () async {
        await detour(['a', 'b']);
        await queue().remove(1);
        await queue().add([track('c')]);
        await queue().remove(0);
        await queue().next();
        await settle();
        expect(playing(), 'c');
        expect(
          container.read(playbackProvider)!.status,
          PlaybackStatus.playing,
        );
      },
    );

    test('the track it will stop at is not preloaded', () async {
      await detour(['a', 'b']);
      await queue().remove(1);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(backend.preloaded, isNull);
      expect([
        for (final p in backend.preloads) ?p?.url.pathSegments.last,
      ], isNot(contains('a.m4a')));
    });
  });

  test('with a current track that is paused, adding neither moves nor starts '
      'it', () async {
    await queue().add([track('a')]);
    await container.read(playbackProvider.notifier).pause();

    await queue().add([track('b')]);
    await queue().playNext([track('c')]);

    expect(currentInQueue(), 'a');
    expect(container.read(playbackProvider)!.status, PlaybackStatus.paused);
    expect(loaded(), ['a.m4a']);
  });

  test(
    'after the last track finished, adding neither moves nor starts it',
    () async {
      await queue().add([track('a')]);
      finishCurrent();
      await settle();

      await queue().add([track('b')]);

      expect(currentInQueue(), 'a');
      expect(
        container.read(playbackProvider)!.status,
        PlaybackStatus.completed,
      );
      expect(loaded(), ['a.m4a']);
    },
  );

  test('clearing the queue stops playback', () async {
    await queue().add([track('a'), track('b')]);

    await queue().clear();

    expect(container.read(queueProvider).isEmpty, isTrue);
    expect(container.read(playbackProvider), isNull);
    expect(backend.calls.last, 'pause');
  });

  /// 播放模式（brief〈播放〉的隨機與循環）接上播放；group 名稱引 brief 那一點。
  group('播放模式', () {
    List<String> order() => [
      for (final e in container.read(queueProvider).entries)
        e.track.ref.trackId,
    ];

    test('單曲循環：a finished track plays again', () async {
      await queue().add([track('a'), track('b')]);
      queue().cycleRepeat();
      queue().cycleRepeat();
      expect(container.read(queueProvider).repeat, Repeat.one);

      finishCurrent();
      await settle();

      expect(currentInQueue(), 'a');
      expect(playing(), 'a');
      expect(loaded(), ['a.m4a', 'a.m4a']);
    });

    test('列表循環：the last finished track goes on to the first', () async {
      await queue().add([track('a'), track('b')]);
      queue().cycleRepeat();
      await queue().next();

      finishCurrent();
      await settle();

      expect(playing(), 'a');
      expect(loaded(), ['a.m4a', 'b.m4a', 'a.m4a']);
    });

    test('開關隨機不打斷正在播的那首', () async {
      await queue().add([track('a'), track('b'), track('c')]);
      await queue().next();

      queue().toggleShuffle();
      expect(container.read(queueProvider).shuffled, isTrue);
      expect(order().first, 'b');
      queue().toggleShuffle();
      expect(container.read(queueProvider).shuffled, isFalse);
      expect(order(), ['a', 'b', 'c']);

      expect(playing(), 'b');
      expect(loaded(), ['a.m4a', 'b.m4a']);
    });

    test('隨機加列表循環：after the whole queue finishes, a reshuffled round '
        'starts playing', () async {
      await queue().add([track('a'), track('b'), track('c')]);
      queue().cycleRepeat();
      queue().toggleShuffle();

      for (var i = 0; i < 3; i++) {
        finishCurrent();
        await settle();
      }

      final now = container.read(queueProvider);
      expect(now.shuffled, isTrue);
      expect(now.currentIndex, 0);
      expect(playing(), now.current!.track.ref.trackId);
      expect(loaded(), hasLength(4));
    });

    test('只開隨機：the last finished track stops there', () async {
      await queue().add([track('a'), track('b'), track('c')]);
      queue().toggleShuffle();

      for (var i = 0; i < 3; i++) {
        finishCurrent();
        await settle();
      }

      expect(container.read(queueProvider).currentIndex, 2);
      expect(
        container.read(playbackProvider)!.status,
        PlaybackStatus.completed,
      );
      expect(loaded(), hasLength(3));
    });

    test('列表循環時用 × 移除正在播的最後一首，接著播第一首', () async {
      await queue().add([track('a'), track('b')]);
      queue().cycleRepeat();
      await queue().next();

      await queue().remove(1);

      expect(playing(), 'a');
      expect(loaded(), ['a.m4a', 'b.m4a', 'a.m4a']);
    });
  });

  group('失敗處理（brief〈播放〉）', () {
    /// 等失敗後的處理（跳下一首、回佇列）做完：它在下一個 microtask 開始。
    Future<void> settleFailures() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
        await settle();
      }
    }

    test('a track that cannot play is skipped: the next one plays and the '
        'failure says so', () async {
      await queue().add([track('gone'), track('b')]);
      await settleFailures();

      expect(currentInQueue(), 'b');
      expect(playing(), 'b');
      expect(failure()!.outcome, FailureOutcome.skipped);
      expect(failure()!.state.track, track('gone'));
      expect(failure()!.state.error, isA<NotFound>());
    });

    test('a stream the CDN keeps refusing (403) is resolved again once, then '
        'skipped', () async {
      backend.failLoadOf = (stream) => stream.url.path == '/a.m4a'
          ? const AudioBackendError(NetworkError(), 'Response code: 403')
          : null;

      await queue().add([track('a'), track('b')]);
      await settleFailures();

      expect(loaded(), ['a.m4a', 'a.m4a', 'b.m4a']);
      expect(playing(), 'b');
      expect(failure()!.outcome, FailureOutcome.skipped);
    });

    test('three failures in a row stop on the third, which stays failed, '
        'and the failure says so', () async {
      await queue().add([
        track('gone1'),
        track('gone2'),
        track('gone3'),
        track('d'),
      ]);
      await settleFailures();

      expect(currentInQueue(), 'gone3');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.failed);
      expect(loaded(), isEmpty);
      expect(failure()!.outcome, FailureOutcome.stopped);
      expect(failure()!.streak, 3);
      expect(failure()!.state.track, track('gone3'));
    });

    test('a track that plays resets the count', () async {
      await queue().add([
        track('gone1'),
        track('gone2'),
        track('ok'),
        track('gone3'),
        track('gone4'),
        track('e'),
      ]);
      await settleFailures();
      expect(playing(), 'ok');

      finishCurrent();
      await settleFailures();

      expect(playing(), 'e');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
      expect(failure()!.streak, 2);
    });

    test('after stopping, the next failure counts from one again', () async {
      await queue().add([
        track('gone1'),
        track('gone2'),
        track('gone3'),
        track('gone4'),
        track('e'),
      ]);
      await settleFailures();
      expect(failure()!.outcome, FailureOutcome.stopped);

      await queue().next();
      await settleFailures();

      expect(failure()!.streak, 1);
      expect(playing(), 'e');
    });

    test('choosing a track yourself starts the count again', () async {
      // 跳過兩首後，第三首（c）還在載入時使用者自己臨時播放一首壞的。
      backend.holdLoad = Completer<void>();
      await queue().add([track('gone1'), track('gone2'), track('c')]);
      await _until(() => backend.calls.contains('load'));
      expect(failure()!.streak, 2);

      await queue().playTemporarily(track('gone9'));
      await settleFailures();

      expect(failure()!.state.track, track('gone9'));
      expect(failure()!.streak, 1);
      expect(failure()!.outcome, FailureOutcome.returnedToQueue);
      backend.holdLoad!.complete();
    });

    test('the last track failing stays there: nothing to skip to', () async {
      await queue().add([track('a'), track('gone')]);
      await queue().next();
      await settleFailures();

      expect(currentInQueue(), 'gone');
      expect(failure()!.outcome, FailureOutcome.stayed);
    });

    test(
      'a source asking for verification stops there instead of skipping',
      () async {
        await queue().add([track('verify'), track('b')]);
        await settleFailures();

        expect(currentInQueue(), 'verify');
        expect(loaded(), isEmpty);
        expect(failure()!.outcome, FailureOutcome.stayed);
        expect(failure()!.state.error, isA<VerificationRequired>());
      },
    );

    test('a blocked source stops there without skipping; preloading it says '
        'nothing until its turn, and playing asks again', () async {
      await queue().add([track('a'), track('blocked'), track('b')]);
      await settle();
      await pumpEventQueue();
      expect(failure(), isNull);
      expect(playing(), 'a');

      await queue().next();
      await settleFailures();
      final first = failure()!;
      expect(currentInQueue(), 'blocked');
      expect(first.outcome, FailureOutcome.stayed);
      expect(first.state.error, isA<SourceBlocked>());

      await container.read(playbackProvider.notifier).resume();
      await settleFailures();
      expect(failure(), isNot(same(first)));
      expect(currentInQueue(), 'blocked');
      expect(loaded(), ['a.m4a']);
    });

    test('a URL the server denied reaches the plugin as refused, and its '
        'block stops the queue; other unusable answers do not', () async {
      await queue().add([track('a'), track('b')]);
      await settle();
      final renew = backend.renews.first!;
      expect((await renew()).url.path, '/a.m4a');
      expect((await renew(refused: true)).url.path, '/a.m4a');
      final blocked = await renew(
        refused: true,
        denied: true,
      ).then<Object?>((_) => null, onError: (Object e) => e);
      expect(blocked, isA<SourceBlocked>());

      backend.emit(
        backend.state.copyWith(
          status: AudioBackendStatus.failed,
          error: () => AudioBackendError(
            blocked! as AppError,
            'renewing the stream failed',
            worthReopening: false,
          ),
        ),
      );
      await settleFailures();
      expect(currentInQueue(), 'a');
      expect(failure()!.outcome, FailureOutcome.stayed);
      expect(failure()!.state.error, isA<SourceBlocked>());
    });
  });

  group('臨時播放（brief〈播放〉）', () {
    TemporaryPlay? temporary() => container.read(temporaryPlayProvider);
    List<String> ids() => [
      for (final e in container.read(queueProvider).entries)
        e.track.ref.trackId,
    ];

    /// 後端回報播到 [position]。
    void at(Duration position) =>
        backend.emit(backend.state.copyWith(position: position));

    /// 最後一次載入之後後端收到的呼叫，不含預載；換到預載的那條也算載入
    /// （記成 `load`）。這一組測臨時播放，預載有沒有及時交給後端看時機。
    List<String> sinceLastLoad() {
      final calls = [
        for (final call in backend.calls)
          if (!call.startsWith('preload')) call == 'switch' ? 'load' : call,
      ];
      return calls.sublist(calls.lastIndexOf('load'));
    }

    Future<void> finishTemporary() async {
      finishCurrent();
      await settle();
    }

    test(
      'plays the track outside the queue and leaves the queue as it was',
      () async {
        await queue().add([track('a'), track('b')]);

        await queue().playTemporarily(track('x'));

        expect(playing(), 'x');
        expect(ids(), ['a', 'b']);
        expect(currentInQueue(), 'a');
        expect(temporary()!.track.ref.trackId, 'x');
      },
    );

    group('the ＋ on the temporary track (decision 0178)', () {
      Track x() => track('x');
      ({bool queued, bool kept}) keeping([String id = 'x']) =>
          container.read(keepingProvider(track(id).ref));
      Future<void> press([String id = 'x']) => queue().toggleKept(track(id));

      test('adds it last, and again takes that one out; the sound goes on and '
          'then returns to the queue', () async {
        await queue().add([track('a'), track('b')]);
        await queue().playTemporarily(x());
        await settle();
        final calls = backend.calls.where((c) => !c.startsWith('preload'));
        final before = calls.toList();

        await press();
        expect(ids(), ['a', 'b', 'x']);
        expect(keeping(), (queued: true, kept: true));

        await press();
        expect(ids(), ['a', 'b']);
        expect(keeping(), (queued: false, kept: false));
        expect(calls.toList(), before, reason: 'nothing touched the sound');
        expect(temporary()!.track, x());

        await finishTemporary();
        expect(playing(), 'a');
      });

      test('leaves a copy the queue already had', () async {
        await queue().add([track('a'), x(), track('b')]);
        await queue().playTemporarily(x());
        expect(keeping(), (queued: true, kept: false));
        await press();
        expect(ids(), ['a', 'x', 'b']);
      });

      test('a copy added elsewhere afterwards stays', () async {
        await queue().add([track('a')]);
        await queue().playTemporarily(x());
        await press();
        await queue().add([x()]);
        final other = container.read(queueProvider).entries.last;
        await press();
        expect(ids(), ['a', 'x']);
        expect(container.read(queueProvider).entries.last, other);
        expect(keeping(), (queued: true, kept: false));
      });

      test('quick presses never add two', () async {
        await queue().add([track('a')]);
        await queue().playTemporarily(x());
        for (var i = 1; i <= 5; i++) {
          unawaited(press());
          expect(ids(), ['a', if (i.isOdd) 'x']);
        }
      });

      test('removed elsewhere, it can be added again', () async {
        await queue().add([track('a')]);
        await queue().playTemporarily(x());
        await press();
        await queue().remove(1);
        expect(keeping(), (queued: false, kept: false));
        await press();
        expect(ids(), ['a', 'x']);
      });

      test('moved to the front, also in a shuffled queue, that one is still '
          'taken out', () async {
        await queue().add([track('a'), track('b'), track('c')]);
        queue().toggleShuffle();
        final order = ids();
        await queue().playTemporarily(x());
        await press();
        queue().move(3, 0);
        expect(ids(), ['x', ...order]);
        await press();
        expect(ids(), order);
        await finishTemporary();
        expect(playing(), order.first);
      });

      test('with an empty queue it plays on after ＋ and after ✓', () async {
        await queue().playTemporarily(x());
        await settle();
        await press();
        expect(ids(), ['x']);
        await press();
        expect(ids(), isEmpty);
        expect(playing(), 'x');
        expect(
          container.read(playbackProvider)!.status,
          PlaybackStatus.playing,
        );
      });

      test('once the queue has reached it, a late press does nothing, and the '
          'next temporary play starts over', () async {
        await queue().add([track('a')]);
        await queue().playTemporarily(x());
        await press();
        await queue().next();
        await queue().next();
        await settle();
        expect(playing(), 'x');
        await press();
        expect(ids(), ['a', 'x']);
        expect(playing(), 'x');

        await queue().add([track('b')]);
        await queue().next();
        await queue().playTemporarily(x());
        expect(keeping(), (queued: false, kept: false));
        await press();
        expect(ids(), ['a', 'x', 'b', 'x']);
        await press();
        expect(ids(), ['a', 'x', 'b']);
      });

      test('two temporary tracks in a row each keep their own', () async {
        await queue().add([track('a')]);
        await queue().playTemporarily(x());
        await press();
        await queue().playTemporarily(track('y'));
        await press('y');
        await queue().playTemporarily(x());
        await press();
        expect(ids(), ['a', 'y']);
      });
    });

    test('播完回到佇列原本那首，從頭播', () async {
      await queue().add([track('a'), track('b')]);
      at(const Duration(seconds: 90));
      await queue().playTemporarily(track('x'));
      await settle();

      await finishTemporary();

      expect(playing(), 'a');
      expect(sinceLastLoad(), ['load', 'play']);
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
      expect(temporary(), isNull);
      expect(currentInQueue(), 'a');
    });

    test('下一首 returns to the queue track instead of moving on', () async {
      await queue().add([track('a'), track('b')]);
      at(const Duration(seconds: 90));
      await queue().playTemporarily(track('x'));
      await settle();

      await queue().next();
      await settle();

      expect(playing(), 'a');
      expect(sinceLastLoad(), ['load', 'play']);
      expect(temporary(), isNull);
    });

    test('上一首 returns to the queue track too', () async {
      await queue().add([track('a'), track('b')]);
      await queue().next();
      at(const Duration(seconds: 90));
      await queue().playTemporarily(track('x'));
      await settle();

      await queue().previous();
      await settle();

      expect(playing(), 'b');
      expect(sinceLastLoad(), ['load', 'play']);
    });

    test('連續臨時播放 goes back to the same queue track', () async {
      await queue().add([track('a'), track('b')]);
      at(const Duration(seconds: 90));
      await queue().playTemporarily(track('x'));
      await settle();
      at(const Duration(seconds: 30));

      await queue().playTemporarily(track('y'));
      await settle();
      expect(playing(), 'y');
      expect(temporary()!.track.ref.trackId, 'y');

      await finishTemporary();
      expect(playing(), 'a');
      expect(sinceLastLoad(), ['load', 'play']);
    });

    test('returning plays even when the queue was paused before', () async {
      await queue().add([track('a')]);
      at(const Duration(seconds: 90));
      await container.read(playbackProvider.notifier).pause();
      await queue().playTemporarily(track('x'));
      await settle();

      await finishTemporary();

      expect(playing(), 'a');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
    });

    test('removing the queue track to return to does not interrupt; it '
        'returns to the track that took its place, from the start', () async {
      await queue().add([track('a'), track('b')]);
      at(const Duration(seconds: 90));
      await queue().playTemporarily(track('x'));
      await settle();

      await queue().remove(0);
      expect(playing(), 'x');
      expect(loaded(), ['a.m4a', 'x.m4a']);

      await finishTemporary();
      expect(playing(), 'b');
      expect(sinceLastLoad(), ['load', 'play']);
    });

    test('adding while playing temporarily does not interrupt it, even with '
        'no queue track to return to', () async {
      await queue().playTemporarily(track('x'));
      await settle();

      await queue().add([track('a')]);
      expect(playing(), 'x');
      expect(loaded(), ['x.m4a']);

      await finishTemporary();
      expect(playing(), 'a');
    });

    test(
      'with nothing in the queue to return to, a finished temporary '
      'track ends temporary play there; adding then plays as usual',
      () async {
        await queue().playTemporarily(track('x'));
        await settle();
        expect(container.read(skipAvailableProvider), (
          previous: false,
          next: false,
        ));

        await finishTemporary();
        expect(playing(), 'x');
        expect(
          container.read(playbackProvider)!.status,
          PlaybackStatus.completed,
        );
        expect(temporary(), isNull);

        await queue().add([track('a')]);
        expect(playing(), 'a');
      },
    );

    test('started after the queue finished, it goes back to the last track '
        'from the start', () async {
      await queue().add([track('a')]);
      at(const Duration(minutes: 3));
      finishCurrent();
      await settle();

      await queue().playTemporarily(track('x'));
      await settle();
      await finishTemporary();

      expect(playing(), 'a');
      expect(sinceLastLoad(), ['load', 'play']);
    });

    test('skipping is on while there is a queue track to return to', () async {
      await queue().add([track('a')]);
      expect(container.read(skipAvailableProvider), (
        previous: false,
        next: false,
      ));

      await queue().playTemporarily(track('x'));

      expect(container.read(skipAvailableProvider), (
        previous: true,
        next: true,
      ));
    });

    test('playing a queue entry ends temporary play', () async {
      await queue().add([track('a'), track('b')]);
      await queue().playTemporarily(track('x'));
      await settle();

      await queue().playAt(1);

      expect(playing(), 'b');
      expect(temporary(), isNull);
      expect(sinceLastLoad(), ['load', 'play']);
    });

    test('clearing the queue stops playback and ends temporary play', () async {
      await queue().add([track('a')]);
      await queue().playTemporarily(track('x'));
      await settle();

      await queue().clear();

      expect(container.read(playbackProvider), isNull);
      expect(temporary(), isNull);
    });

    test('a temporary track that fails returns to the queue like a finished '
        'one', () async {
      await queue().add([track('a')]);
      at(const Duration(seconds: 90));
      // 重新解析也開不了的串流。
      backend.failLoadOf = (stream) => stream.url.path == '/x.m4a'
          ? const AudioBackendError(NetworkError(), 'x')
          : null;

      final statuses = <String>[];
      container.listen(playbackProvider, (_, next) {
        statuses.add('${next?.track.ref.trackId} ${next?.status.name}');
      });

      await queue().playTemporarily(track('x'));
      // 失敗之後下一個 microtask 才回去。
      await Future<void>.delayed(Duration.zero);
      await settle();

      expect(statuses, contains('x failed'));
      expect(loaded(), ['a.m4a', 'x.m4a', 'x.m4a', 'a.m4a']);
      expect(playing(), 'a');
      expect(sinceLastLoad(), ['load', 'play']);
      expect(temporary(), isNull);
      expect(failure()!.outcome, FailureOutcome.returnedToQueue);
      expect(failure()!.state.track, track('x'));
    });

    test('單曲循環 does not repeat a temporary track', () async {
      await queue().add([track('a')]);
      queue()
        ..cycleRepeat()
        ..cycleRepeat();
      await queue().playTemporarily(track('x'));
      await settle();

      await finishTemporary();

      expect(playing(), 'a');
    });

    test('隨機時臨時播放：播完回到佇列原本那首，接下來照打亂的順序播', () async {
      await queue().add([for (final id in 'abcdef'.split('')) track(id)]);
      queue().toggleShuffle();
      await queue().next();
      final shuffled = ids();
      final back = currentInQueue()!;

      await queue().playTemporarily(track('x'));
      await settle();
      await finishTemporary();

      expect(playing(), back);
      expect(ids(), shuffled);
      finishCurrent();
      await settle();
      expect(playing(), shuffled[shuffled.indexOf(back) + 1]);
    });

    test('臨時播放中開隨機：回到的仍是原本那首，它排在最上方，關掉隨機時恢復原順序', () async {
      await queue().add([for (final id in 'abcdef'.split('')) track(id)]);
      await queue().next();
      await queue().playTemporarily(track('x'));
      await settle();

      queue().toggleShuffle();
      expect(playing(), 'x');
      expect(ids().first, 'b');
      await finishTemporary();
      expect(playing(), 'b');

      queue().toggleShuffle();
      expect(ids(), ['a', 'b', 'c', 'd', 'e', 'f']);
      expect(currentInQueue(), 'b');
    });

    test('列表循環時在最後一首臨時播放：回到最後一首，播完接第一首', () async {
      await queue().add([track('a'), track('b')]);
      queue().cycleRepeat();
      await queue().next();
      await queue().playTemporarily(track('x'));
      await settle();

      await finishTemporary();
      expect(playing(), 'b');
      finishCurrent();
      await settle();
      expect(playing(), 'a');
    });

    /// 「接下來」由第一首起（臨時播放時含佇列的目前那首）。
    List<String> upNext() =>
        ids().sublist(container.read(queueProvider).currentIndex!);

    group('接下來每一首都能拖，畫面怎麼排就怎麼播（決定 0154）', () {
      Future<void> detour() async {
        await queue().add([track('a'), track('b'), track('c')]);
        at(const Duration(seconds: 102));
        await queue().playTemporarily(track('x'));
        await settle();
      }

      /// 播完臨時那首之後，一首接一首記下播了誰。
      Future<List<String?>> played() async {
        await finishTemporary();
        final played = [playing()];
        while (container.read(queueProvider).hasNext) {
          finishCurrent();
          await settle();
          played.add(playing());
        }
        return played;
      }

      test('放到被打斷的那首前面：先播它，再播被打斷的那首', () async {
        await detour();
        queue().move(1, 0);
        expect(upNext(), ['b', 'a', 'c']);
        expect(currentInQueue(), 'b');
        expect(await played(), ['b', 'a', 'c']);
      });

      test('被打斷的那首拖到最後：照畫面的順序播', () async {
        await detour();
        queue().move(0, 2);
        expect(upNext(), ['b', 'c', 'a']);
        expect(await played(), ['b', 'c', 'a']);
      });

      test('換了下一首，預載也跟著換，從頭開始', () async {
        await detour();
        queue().move(2, 0);
        await _until(() => backend.preloaded?.url.pathSegments.last == 'c.m4a');
        backend.calls.clear();

        await queue().next();

        expect(playing(), 'c');
        expect(backend.calls.take(2), ['switch', 'play']);
        expect(backend.calls.where((c) => c.startsWith('seek')), isEmpty);
      });

      test('下一首播放：排在「接下來」最前面', () async {
        await detour();
        await queue().playNext([track('y'), track('z')]);
        expect(upNext(), ['y', 'z', 'a', 'b', 'c']);
        expect(playing(), 'x');
        await finishTemporary();
        expect(playing(), 'y');
      });

      test('移到下一首：接下來的與播過的都到最前面', () async {
        await queue().add([track('p'), track('a'), track('b')]);
        await queue().next();
        await queue().playTemporarily(track('x'));
        await settle();

        queue().moveToNext(2);
        expect(upNext(), ['b', 'a']);
        queue().moveToNext(0);
        expect(upNext(), ['p', 'b', 'a']);
        await finishTemporary();
        expect(playing(), 'p');
      });

      test('隨機時拖到被打斷的那首前面，關掉隨機時從換上來的那首接著播', () async {
        await queue().add([for (final id in 'abcdef'.split('')) track(id)]);
        queue().toggleShuffle();
        await queue().playTemporarily(track('x'));
        await settle();
        final dragged = upNext()[2];

        queue().move(2, 0);
        expect(upNext().first, dragged);
        queue().toggleShuffle();
        expect(currentInQueue(), dragged);
        await finishTemporary();
        expect(playing(), dragged);
      });
    });

    group('隨機開著時把歌排到最前面，再關掉隨機：接在被打斷的那首前面，不從頭重來', () {
      const original = ['1', '2', '3', '4', '5', '6', '7', '8'];

      /// 原順序裡的 8 首、播到第 5 首，開隨機、在打亂的順序裡往下走
      /// [advance] 首，臨時播放別的。回傳被打斷的那首。
      Future<String> interrupt({int advance = 0}) async {
        await queue().add([for (final id in original) track(id)]);
        await queue().playAt(4);
        queue().toggleShuffle();
        for (var i = 0; i < advance; i++) {
          await queue().next();
        }
        final interrupted = currentInQueue()!;
        await queue().playTemporarily(track('x'));
        await settle();
        return interrupted;
      }

      /// 關掉隨機後應有的整個順序：[front] 接在 [interrupted] 前面。
      void expectOrder(String interrupted, List<String> front) {
        final rest = [
          for (final id in original)
            if (!front.contains(id)) id,
        ];
        final at = rest.indexOf(interrupted);
        expect(upNext(), [...front, ...rest.skip(at)]);
        expect(ids(), [...rest.take(at), ...front, ...rest.skip(at)]);
        expect(currentInQueue(), front.first);
      }

      final ways = <String, (String, Future<void> Function(String id))>{
        '下一首播放': ('n', (id) => queue().playNext([track(id)])),
        '拖到最前面': (
          '7',
          (id) async => queue().move(
            ids().indexOf(id),
            container.read(queueProvider).currentIndex!,
          ),
        ),
        '移到下一首': ('7', (id) async => queue().moveToNext(ids().indexOf(id))),
      };

      for (final MapEntry(key: how, value: (id, put)) in ways.entries) {
        for (final advance in [0, 2]) {
          test('$how，在打亂的順序裡走了 $advance 首', () async {
            final interrupted = await interrupt(advance: advance);
            final n = id == interrupted ? '8' : id;
            await put(n);
            queue().toggleShuffle();
            expectOrder(interrupted, [n]);
          });
        }

        test('$how，歌已經開始播才關隨機', () async {
          final interrupted = await interrupt();
          await put(id);
          await finishTemporary();
          expect(playing(), id);

          queue().toggleShuffle();
          expectOrder(interrupted, [id]);
          finishCurrent();
          await settle();
          expect(playing(), interrupted);
        });
      }

      test('連續插入好幾首', () async {
        final interrupted = await interrupt();
        await queue().playNext([track('n1'), track('n2')]);
        await queue().playNext([track('n3')]);
        queue().toggleShuffle();
        expectOrder(interrupted, ['n3', 'n1', 'n2']);
      });
    });

    test('放到停住的前一首前面、還沒播的歌照常播，不算播過的前一首', () async {
      await queue().add([track('p'), track('a')]);
      await queue().next();
      await queue().playTemporarily(track('x'));
      await settle();
      await queue().remove(1);
      await queue().add([track('b')]);
      queue().move(1, 0);
      expect(ids(), ['b', 'p']);
      expect(currentInQueue(), 'b');

      await finishTemporary();
      expect(playing(), 'b');
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
    });

    group('一組分 P（brief〈播放〉：整組當成一首）', () {
      final parts = [track('p1'), track('p2'), track('p3')];

      test('播完一個分 P 接著播下一個，播完整組才回佇列原本那首、從頭播', () async {
        await queue().add([track('a'), track('b')]);
        at(const Duration(seconds: 90));
        await queue().playGroupTemporarily(parts);
        await settle();
        expect(playing(), 'p1');

        await finishTemporary();
        expect(playing(), 'p2');
        expect(temporary()!.track.ref.trackId, 'p2');
        await finishTemporary();
        expect(playing(), 'p3');
        expect(ids(), ['a', 'b']);
        expect(currentInQueue(), 'a');

        await finishTemporary();
        expect(playing(), 'a');
        expect(sinceLastLoad(), ['load', 'play']);
        expect(temporary(), isNull);
      });

      test('組內的下一首、上一首在組內移動，到了兩端才回佇列', () async {
        await queue().add([track('a'), track('b')]);
        await queue().next();
        at(const Duration(seconds: 90));
        await queue().playGroupTemporarily(parts);
        await settle();

        await queue().next();
        await settle();
        expect(playing(), 'p2');
        await queue().next();
        await settle();
        expect(playing(), 'p3');
        await queue().previous();
        await settle();
        expect(playing(), 'p2');
        await queue().previous();
        await settle();
        expect(playing(), 'p1');
        expect(temporary(), isNotNull);

        await queue().previous();
        await settle();
        expect(playing(), 'b');
        expect(sinceLastLoad(), ['load', 'play']);
        expect(temporary(), isNull);
      });

      test('最後一個分 P 按下一首回到佇列', () async {
        await queue().add([track('a')]);
        at(const Duration(seconds: 90));
        await queue().playGroupTemporarily(parts, start: 2);
        await settle();
        expect(playing(), 'p3');

        await queue().next();
        await settle();
        expect(playing(), 'a');
        expect(sinceLastLoad(), ['load', 'play']);
      });

      test('沒有佇列可回時，上一首、下一首只在組內能按', () async {
        await queue().playGroupTemporarily(parts);
        await settle();
        expect(container.read(skipAvailableProvider), (
          previous: false,
          next: true,
        ));

        await queue().next();
        await queue().next();
        await settle();
        expect(container.read(skipAvailableProvider), (
          previous: true,
          next: false,
        ));
      });

      test('組內一個分 P 播不了就跳下一個分 P，佇列不動', () async {
        await queue().add([track('a')]);
        backend.failLoadOf = (stream) => stream.url.path == '/p1.m4a'
            ? const AudioBackendError(NetworkError(), 'p1')
            : null;

        await queue().playGroupTemporarily(parts);
        await Future<void>.delayed(Duration.zero);
        await settle();

        expect(playing(), 'p2');
        expect(temporary()!.track.ref.trackId, 'p2');
        expect(failure()!.outcome, FailureOutcome.skipped);
        expect(currentInQueue(), 'a');
      });

      test('最後一個分 P 播不了就回到佇列', () async {
        await queue().add([track('a')]);
        at(const Duration(seconds: 90));
        backend.failLoadOf = (stream) => stream.url.path == '/p3.m4a'
            ? const AudioBackendError(NetworkError(), 'p3')
            : null;

        await queue().playGroupTemporarily(parts, start: 2);
        await Future<void>.delayed(Duration.zero);
        await settle();

        expect(playing(), 'a');
        expect(failure()!.outcome, FailureOutcome.returnedToQueue);
        expect(temporary(), isNull);
      });

      test('連續臨時播放：組內時再臨時播放別首，回去的仍是佇列原本那首', () async {
        await queue().add([track('a')]);
        at(const Duration(seconds: 90));
        await queue().playGroupTemporarily(parts);
        await settle();

        await queue().playTemporarily(track('x'));
        await settle();
        await finishTemporary();

        expect(playing(), 'a');
        expect(sinceLastLoad(), ['load', 'play']);
      });
    });
  });

  group('預載下一首（brief〈播放〉）', () {
    String? preloaded() => backend.preloaded?.url.pathSegments.last;

    Future<void> preloadedIs(String? file) => _until(() => preloaded() == file);

    test(
      'once a track sounds, the next track in the queue is preloaded',
      () async {
        await queue().add([track('a'), track('b'), track('c')]);
        await settle();

        await preloadedIs('b.m4a');
        expect(backend.preloads, hasLength(1));
      },
    );

    test('pressing next plays the preloaded track without resolving it '
        'again', () async {
      await queue().add([track('a'), track('b'), track('c')]);
      await preloadedIs('b.m4a');
      backend.calls.clear();

      await queue().next();

      expect(playing(), 'b');
      expect(backend.calls.take(2), ['switch', 'play']);
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
      // 接著預載再下一首。
      await preloadedIs('c.m4a');
    });

    test(
      'pressing next onto the last track still switches to the preload',
      () async {
        await queue().add([track('a'), track('b')]);
        await preloadedIs('b.m4a');
        backend.calls.clear();

        await queue().next();
        await pumpEventQueue();

        expect(playing(), 'b');
        expect(backend.calls.first, 'switch');
      },
    );

    test('a track finishing moves on to the preloaded one, keeping the sound '
        'going', () async {
      await queue().add([track('a'), track('b')]);
      await preloadedIs('b.m4a');
      backend.calls.clear();

      backend.advance();
      await _until(() => playing() == 'b');
      await settle();

      expect(currentInQueue(), 'b');
      expect(backend.calls.take(2), ['load current', 'play']);
      expect(container.read(playbackProvider)!.status, PlaybackStatus.playing);
    });

    test(
      'moving a track, playing next and shuffling change the preload',
      () async {
        await queue().add([track('a'), track('b'), track('c'), track('d')]);
        await preloadedIs('b.m4a');

        queue().move(2, 1);
        await preloadedIs('c.m4a');

        await queue().playNext([track('x')]);
        await preloadedIs('x.m4a');

        queue().toggleShuffle();
        final upcoming = container.read(queueProvider).upcoming!.track;
        await preloadedIs('${upcoming.ref.trackId}.m4a');
      },
    );

    test('nothing is preloaded after the last track; list repeat preloads '
        'the first', () async {
      await queue().add([track('a')]);
      await settle();
      await pumpEventQueue(times: 20);
      expect(backend.preloads, isEmpty);

      queue().cycleRepeat();
      expect(container.read(queueProvider).repeat, Repeat.all);
      await _until(() => backend.preloads.isNotEmpty);
      expect(preloaded(), 'a.m4a');
    });

    test('repeat one preloads the same track again', () async {
      await queue().add([track('a'), track('b')]);
      await preloadedIs('b.m4a');

      queue()
        ..cycleRepeat()
        ..cycleRepeat();
      expect(container.read(queueProvider).repeat, Repeat.one);

      await preloadedIs('a.m4a');
    });

    test('during temporary play the track to go back to is preloaded, and '
        'going back switches to it and starts it over', () async {
      await queue().add([track('a'), track('b')]);
      await settle();
      backend.emit(
        backend.state.copyWith(position: const Duration(minutes: 1)),
      );
      await queue().playTemporarily(track('x'));
      await settle();
      await preloadedIs('a.m4a');
      backend.calls.clear();

      await queue().next();

      expect(playing(), 'a');
      // 先停住再跳，不會聽到開頭。
      expect(backend.calls.take(4), [
        'switch', 'play', //
      ]);
    });

    test('playing a group of parts preloads the next part, and the last part '
        'preloads the queue track to go back to', () async {
      await queue().add([track('a')]);
      await settle();
      await queue().playGroupTemporarily([track('p1'), track('p2')]);
      await settle();
      await preloadedIs('p2.m4a');

      await queue().next();
      await settle();
      expect(playing(), 'p2');
      await preloadedIs('a.m4a');
    });
  });
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('until');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
