import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_audio_backend.dart';
import '../support/fake_http.dart';
import '../support/fake_network.dart';
import '../support/fjs.dart';

/// 沒有網路時在原地等（決定 0155）：插件跑在真的引擎裡，音訊後端、網路與時鐘是
/// 假的。
void main() {
  late Directory logDir;
  late Log log;
  late PluginHost host;
  late FakeAudioBackend backend;
  late FakeNetwork network;
  late ProviderContainer container;
  late DateTime now;
  late int asks;
  void Function()? onAsk;

  /// 音源多久才回應；設了就讓它等。
  late Duration answerAfter;
  late _FakeBackgroundTime background;

  /// 音源連得到嗎；連不到時插件拿到 `network`。
  late bool sourceUp;

  Track track(String id) => Track(
    ref: TrackRef(pluginId: 'songs', trackId: id),
    title: id,
    author: 'A',
  );
  final a = track('a');
  final b = track('b');
  final c = track('c');

  ProviderContainer create({SavedQueue? saved}) => ProviderContainer(
    overrides: [
      logProvider.overrideWithValue(log),
      pluginHostProvider.overrideWith((_) => host),
      audioBackendProvider.overrideWithValue(backend),
      networkCheckProvider.overrideWithValue(network),
      backgroundTimeProvider.overrideWithValue(background),
      playbackClockProvider.overrideWithValue(() => now),
      savedQueueProvider.overrideWithValue(saved),
      networkWaitProvider.overrideWithValue(
        const NetworkWait(
          every: Duration(milliseconds: 20),
          slowResolve: Duration(milliseconds: 100),
        ),
      ),
      stallTimeoutsProvider.overrideWithValue(
        const StallTimeouts(
          starting: Duration(milliseconds: 150),
          playing: Duration(milliseconds: 150),
        ),
      ),
    ],
    retry: (_, _) => null,
  );

  /// 依序記進播放紀錄的曲目 id。
  late List<String> recorded;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_waiting_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    asks = 0;
    onAsk = null;
    answerAfter = Duration.zero;
    sourceUp = true;
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: jsonEncode({
            'id': 'songs',
            'name': 'Songs',
            'version': '1.0.0',
            'capabilities': ['search', 'resolveStream'],
            'domains': ['*.example.com', 'api.example.com'],
            'mediaDomains': ['cdn.example.com'],
          }),
          code: '''
            export async function search() { return { tracks: [] }; }
            export async function resolveStream({ trackId }) {
              await host.http.request({ url: 'https://api.example.com/' + trackId });
              return { url: 'https://cdn.example.com/' + trackId + '.m4a' };
            }
          ''',
        ),
      ],
      log: log,
      httpAdapter: FakeHttp((_) async {
        asks++;
        onAsk?.call();
        // 斷網時發出的，網路回來了也救不回那條連線。
        final up = sourceUp;
        if (answerAfter > Duration.zero) {
          await Future<void>.delayed(answerAfter);
        }
        if (!up) throw const SocketException('down');
        return const FakeResponse(200);
      }),
    );
    backend = FakeAudioBackend();
    network = FakeNetwork();
    background = _FakeBackgroundTime();
    now = DateTime.utc(2027, 1, 15, 8);
    container = create();
    recorded = [];
    container.listen(
      playHistoryProvider,
      (_, next) => recorded.add(next.first.ref.trackId),
    );
  });
  tearDown(() async {
    container.dispose();
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  PlaybackState? current() => container.read(playbackProvider);
  Playback playback() => container.read(playbackProvider.notifier);
  QueueController queue() => container.read(queueProvider.notifier);
  bool waiting() => current()?.status == PlaybackStatus.waitingForNetwork;
  bool playing() => current()?.status == PlaybackStatus.playing;

  void disconnect() => sourceUp = network.up = false;
  void reconnect() => sourceUp = network.up = true;

  const at = Duration(minutes: 2);

  /// 播到 [at] 斷網，手上的播完了。
  Future<void> runDry([List<Track>? tracks]) async {
    await queue().add(tracks ?? [a, b, c]);
    await _until(playing);
    await _until(() => backend.preloaded != null);
    backend.emit(backend.state.copyWith(position: at));
    disconnect();
    backend.emit(
      backend.state.copyWith(
        status: AudioBackendStatus.failed,
        playing: false,
        error: () => const AudioBackendError.networkAway(),
      ),
    );
    await _until(waiting);
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 250));

  Future<String> closeAndReadLog() async {
    await log.close();
    return File('${logDir.path}/${Log.fileName}').readAsStringSync();
  }

  test('losing the network keeps the track, the position and the queue, and '
      'goes on by itself from there', () async {
    await runDry();
    await settle(); // 比看門狗的門檻久

    expect(waiting(), isTrue);
    expect(current()!.playing, isTrue);
    expect(current()!.position, at);
    expect(container.read(queueProvider).currentIndex, 0);
    expect(container.read(playbackFailureProvider), isNull);

    final asked = asks;
    backend.calls.clear();
    reconnect();
    await _until(playing);

    expect(current()!.track, a);
    expect(backend.calls.where((c) => c != 'pause').take(3), [
      'load', 'seek ${at.inMilliseconds}', 'play', //
    ]);
    expect(asks - asked, 1);
    expect(container.read(playbackFailureProvider), isNull);
  });

  test('while it waits the source is not asked, one handshake runs at a time '
      'and the log gets one line each way', () async {
    await runDry();
    final asked = asks;
    network.asked.clear();
    // 等到檢查過好幾次，不看過了多久：機器忙的時候同樣的時間檢查得少。
    await _until(() => network.asked.length > 3);

    expect(asks, asked);
    expect(network.asked.toSet(), {'api.example.com'});
    reconnect();
    await _until(playing);
    await settle();

    final text = await closeAndReadLog();
    expect('No network; waiting'.allMatches(text), hasLength(1));
    expect('The network is back'.allMatches(text), hasLength(1));
    expect(text, isNot(contains('Playback failed')));
  });

  test('once it plays, nobody checks the network', () async {
    await runDry();
    reconnect();
    await _until(playing);
    network.asked.clear();
    await settle();
    expect(network.asked, isEmpty);
  });

  test('a network that comes and goes is not a reason to ask the source over '
      'and over', () async {
    await runDry();
    final asked = asks;
    // 握手通得過，一去要串流又斷了。
    onAsk = () => network.up = false;
    network.up = true;
    await _until(() => asks > asked);
    await _until(waiting);
    onAsk = null;
    network.up = true;
    await settle();
    expect(asks - asked, 1);

    now = now.add(const Duration(seconds: 31));
    sourceUp = true;
    await _until(playing);
    expect(asks - asked, 2);
    expect(current()!.position, at);
  });

  test('pausing while it waits: nothing sounds when the network is back, and '
      'play goes on from there', () async {
    await runDry();
    await playback().pause();
    expect(current()!.status, PlaybackStatus.paused);
    network.asked.clear();
    reconnect();
    await settle();

    expect(current()!.status, PlaybackStatus.paused);
    expect(network.asked, isEmpty);
    expect(backend.state.playing, isFalse);

    backend.calls.clear();
    await playback().resume();
    expect(playing(), isTrue);
    expect(backend.calls, contains('seek ${at.inMilliseconds}'));
  });

  test('waiting longer than 10 minutes becomes a pause that stays', () async {
    await runDry();
    now = now.add(const Duration(minutes: 9, seconds: 59));
    await settle();
    expect(waiting(), isTrue);

    // 睡眠時也算：醒來時網路就算已經回來也不自己響。
    now = now.add(const Duration(hours: 2));
    reconnect();
    await _until(() => !waiting());
    expect(current()!.status, PlaybackStatus.paused);
    expect(current()!.position, at);
    await settle();
    expect(current()!.status, PlaybackStatus.paused);
    expect(backend.state.playing, isFalse);
  });

  test('another track while it waits: waits at that one without asking the source, then '
      'plays it from the start', () async {
    await runDry();
    final asked = asks;
    await queue().playAt(2); // 沒有預載到它。

    expect(waiting(), isTrue);
    expect(current()!.track, c);
    expect(current()!.position, Duration.zero);
    await settle();
    expect(asks, asked);
    expect(container.read(playbackFailureProvider), isNull);

    backend.calls.clear();
    reconnect();
    await _until(playing);
    expect(current()!.track, c);
    expect(backend.calls, isNot(contains(startsWith('seek'))));
  });

  test('next while it waits plays what the preload has', () async {
    await queue().add([a, b]);
    await _until(() => backend.preloaded != null);
    disconnect();
    backend.emit(
      backend.state.copyWith(
        status: AudioBackendStatus.failed,
        playing: false,
        error: () => const AudioBackendError.networkAway(),
      ),
    );
    await _until(waiting);
    final asked = asks;

    await queue().next();

    expect(backend.calls, contains('switch'));
    expect(current()!.track, b);
    expect(playing(), isTrue);
    expect(asks, asked);
  });

  test('dragging while it waits moves where it goes on', () async {
    await runDry();
    await playback().seek(const Duration(minutes: 1));
    expect(waiting(), isTrue);
    expect(current()!.position, const Duration(minutes: 1));
    backend.calls.clear();
    reconnect();
    await _until(playing);
    expect(backend.calls, contains('seek 60000'));
  });

  test('a new track without a network waits at it', () async {
    disconnect();
    await queue().add([a, b]);
    await _until(waiting);
    expect(current()!.track, a);
    reconnect();
    await _until(playing);
    expect(current()!.track, a);
    expect(container.read(playbackFailureProvider), isNull);
  });

  test('a source that never answers without a network: waits without the '
      'connection having to time out, and asks anew when it is back', () async {
    final stuck = Completer<void>();
    final slow = PluginHost(
      bundles: [
        PluginBundle(
          manifest: jsonEncode({
            'id': 'songs',
            'name': 'Songs',
            'version': '1.0.0',
            'capabilities': ['resolveStream'],
            'domains': ['api.example.com'],
            'mediaDomains': ['cdn.example.com'],
          }),
          code: '''
            let n = 0;
            export async function resolveStream({ trackId }) {
              if (n++ === 0) await new Promise((r) => setTimeout(r, 5000));
              return { url: 'https://cdn.example.com/' + trackId + '.m4a' };
            }
          ''',
        ),
      ],
      log: log,
      httpAdapter: FakeHttp((_) => const FakeResponse(200)),
    );
    addTearDown(() async {
      stuck.complete();
      await slow.close();
    });
    await host.close();
    host = slow;
    network.up = false;
    final watch = Stopwatch()..start();
    unawaited(playback().play(a));
    await _until(waiting);
    network.up = true;
    await _until(playing);
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('a check that comes back after the track started playing does not '
      'stop it', () async {
    answerAfter = const Duration(milliseconds: 200);
    network.hold = Completer<void>();
    await queue().add([a, b]);
    await _until(playing);
    backend.emit(backend.state.copyWith(position: const Duration(seconds: 2)));
    network.up = false;
    network.hold!.complete();
    await settle();

    expect(playing(), isTrue);
    expect(current()!.position, const Duration(seconds: 2));
    expect(backend.calls, isNot(contains('pause')));
  });

  test('a network too slow for the handshake but not for the source: what the '
      'source answers is played', () async {
    answerAfter = const Duration(milliseconds: 400);
    network.up = false;
    unawaited(queue().add([a, b]));
    await _until(waiting);
    await playback().seek(const Duration(seconds: 30));
    await _until(playing);

    expect(asks, lessThanOrEqualTo(2)); // 這首一次，加上預載的下一首。
    expect(current()!.track, a);
    expect(backend.calls, contains('seek 30000'));
  });

  test('an answer that comes after pausing or choosing another track plays '
      'nothing', () async {
    answerAfter = const Duration(milliseconds: 400);
    network.up = false;
    unawaited(queue().add([a, b]));
    await _until(waiting);
    await playback().pause();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(current()!.status, PlaybackStatus.paused);
    expect(backend.loaded, isEmpty);

    unawaited(playback().resume());
    await _until(waiting);
    unawaited(queue().playAt(1));
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(current()!.track, b);
    expect(waiting(), isTrue);
    expect(backend.loaded, isEmpty);
  });

  group('a request that was stuck when the network came back (ISSUES 33)', () {
    /// 斷網時點 a，音源 [answerAfter] 後才報連不上；第一次檢查還沒回答，網路就
    /// 回來了。
    Future<void> tapAndGetTheNetworkBack() async {
      disconnect();
      answerAfter = const Duration(milliseconds: 400);
      network.hold = Completer<void>();
      unawaited(queue().add([a, b]));
      await _until(() => asks == 1);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      reconnect();
      answerAfter = Duration.zero;
      network.hold!.complete();
      network.hold = null;
    }

    test('is asked once more, and the track plays', () async {
      await tapAndGetTheNetworkBack();
      await _until(playing);
      expect(current()!.track, a);
      expect(container.read(playbackFailureProvider), isNull);
      expect(backend.loaded, hasLength(1));
    });

    test('also from the position to start at', () async {
      container.dispose();
      container = create(saved: SavedQueue(Queue.empty.add([a, b]), at));
      container.read(queueProvider);
      disconnect();
      answerAfter = const Duration(milliseconds: 400);
      network.hold = Completer<void>();
      unawaited(playback().resume());
      await _until(() => asks == 1);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      reconnect();
      answerAfter = Duration.zero;
      network.hold!.complete();
      await _until(playing);
      expect(current()!.track, a);
      expect(backend.calls, contains('seek ${at.inMilliseconds}'));
    });

    test('also when paused and played again meanwhile', () async {
      disconnect();
      answerAfter = const Duration(milliseconds: 400);
      network.hold = Completer<void>();
      unawaited(queue().add([a, b]));
      await _until(() => asks == 1);
      await playback().pause();
      reconnect();
      answerAfter = Duration.zero;
      unawaited(playback().resume());
      network.hold!.complete();
      await _until(playing);
      expect(current()!.track, a);
      expect(container.read(playbackFailureProvider), isNull);
    });

    test('is not asked again after leaving the track or pausing', () async {
      disconnect();
      answerAfter = const Duration(milliseconds: 300);
      unawaited(queue().add([a]));
      await _until(() => asks == 1);
      await playback().pause();
      reconnect();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(asks, 1);
      expect(current()!.status, PlaybackStatus.paused);
    });
  });

  group('a next track that cannot be preloaded (ISSUES 39)', () {
    /// a 在播，b 預載失敗；之後每次暫停再播、拖動後，b 被問了幾次。
    Future<int> asksForNext({required bool networkStays}) async {
      await queue().add([a]);
      await _until(playing);
      final before = asks;
      sourceUp = false;
      network.up = networkStays;
      await queue().add([b]);
      await _until(() => asks > before);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      for (var i = 0; i < 3; i++) {
        await playback().pause();
        await playback().resume();
        await playback().seek(Duration(seconds: 10 + i));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return asks - before;
    }

    test('is asked for once, however often the current one is paused or '
        'dragged; its turn asks again', () async {
      expect(await asksForNext(networkStays: true), 1);
      sourceUp = true;
      await queue().next();
      await _until(playing);
      expect(current()!.track, b);
    });

    test(
      'is asked for again when another track became next in between',
      () async {
        await asksForNext(networkStays: true);
        final before = asks;
        sourceUp = true;
        await queue().playNext([c]);
        await _until(() => backend.preloaded != null);
        await queue().remove(1);
        await _until(() => asks == before + 2);
        await _until(() => backend.preloaded?.url.pathSegments.last == 'b.m4a');
      },
    );

    test('is tried again when only the network was missing', () async {
      expect(await asksForNext(networkStays: false), greaterThan(1));
      reconnect();
      await playback().pause();
      await playback().resume();
      await _until(() => backend.preloaded != null);
    });
  });

  test('a source that stays unreachable with a network is asked twice, then '
      'skipped', () async {
    sourceUp = false;
    PlaybackFailure? first;
    int? askedForFirst;
    container.listen(playbackFailureProvider, (_, next) {
      first ??= next;
      askedForFirst ??= asks;
    });
    unawaited(queue().add([a, b, c]));
    await _until(() => first != null);
    expect(first!.state.track, a);
    expect(first!.outcome, FailureOutcome.skipped);
    expect(askedForFirst, 2);
  });

  test('a slow source with a network is asked once', () async {
    answerAfter = const Duration(milliseconds: 500);
    unawaited(queue().add([a]));
    await _until(playing);
    expect(asks, 1);
  });

  test(
    'without a network the source is asked once, and one check decides',
    () async {
      disconnect();
      unawaited(queue().add([a]));
      await _until(waiting);
      expect(asks, 1);
      expect(network.asked.length, lessThanOrEqualTo(2)); // 判斷一次，開始等一次。
    },
  );

  group('a source asked without a network that hangs until its connection '
      'times out: once the network is back, playing that track again plays '
      'it', () {
    /// 斷網時點 a（音源過很久才報連不上），[leave] 離開它；網路回來後 [back]
    /// 再播它。不能接到卡住的那次而當成播不了。
    Future<void> check({
      required Future<void> Function() leave,
      required Future<void> Function() back,
      Duration leaveAfter = const Duration(milliseconds: 30),
      Duration backAfter = const Duration(milliseconds: 200),
    }) async {
      final statuses = <String>[];
      container.listen(
        playbackProvider,
        (_, next) => statuses.add('${next?.track.title}:${next?.status.name}'),
      );
      disconnect();
      answerAfter = const Duration(milliseconds: 1500);
      unawaited(queue().add([a, b, c]));
      await _until(() => asks == 1);
      await Future<void>.delayed(leaveAfter);
      unawaited(leave());
      await Future<void>.delayed(backAfter);

      reconnect();
      answerAfter = Duration.zero;
      unawaited(back());
      await _until(() => current()?.track == a && playing());

      expect(statuses, isNot(contains('a:failed')), reason: '$statuses');
      expect(container.read(playbackFailureProvider), isNull);
    }

    // 換到的那首還沒發現沒有網路。
    const soon = Duration(milliseconds: 30);

    test(
      'paused before it is known that there is no network',
      () => check(
        leave: () => playback().pause(),
        back: () => playback().resume(),
      ),
    );
    test(
      'paused while waiting',
      () => check(
        leaveAfter: const Duration(milliseconds: 180),
        leave: () => playback().pause(),
        back: () => playback().resume(),
      ),
    );
    test(
      'stopped',
      () =>
          check(leave: () => playback().stop(), back: () => queue().playAt(0)),
    );
    test(
      'stopped at its start',
      () => check(
        leave: () => playback().stopAt(a),
        back: () => playback().resume(),
      ),
    );
    test(
      'the queue cleared',
      () =>
          check(leave: () => queue().clear(), back: () => queue().add([a, b])),
    );
    test(
      'next, then previous',
      () => check(
        backAfter: soon,
        leave: () => queue().next(),
        back: () => queue().previous(),
      ),
    );
    test(
      'another track played temporarily, then back to the queue',
      () => check(
        backAfter: soon,
        leave: () => queue().playTemporarily(c),
        back: () => queue().next(),
      ),
    );
    test(
      'played temporarily, left for another, then again',
      () => check(
        backAfter: soon,
        leave: () => queue().playTemporarily(c),
        back: () => queue().playTemporarily(a),
      ),
    );
    test('asked for as the preload, then next', () async {
      await queue().add([b]);
      await _until(playing);
      disconnect();
      answerAfter = const Duration(milliseconds: 1500);
      final asked = asks;
      await queue().add([a]);
      await _until(() => asks == asked + 1);
      reconnect();
      answerAfter = Duration.zero;
      unawaited(queue().next());
      await _until(() => current()?.track == a && playing());
      expect(container.read(playbackFailureProvider), isNull);
    });
    test(
      'waited too long',
      () => check(
        leaveAfter: const Duration(milliseconds: 180),
        leave: () async {
          now = now.add(const Duration(minutes: 11));
          await _until(() => current()!.status == PlaybackStatus.paused);
        },
        back: () => playback().resume(),
      ),
    );
    test(
      'no background time left',
      () => check(
        leaveAfter: const Duration(milliseconds: 180),
        leave: () async => background.expire!(),
        back: () => playback().resume(),
      ),
    );
  });

  test('after a restart without a network: waits, then plays from the saved '
      'position', () async {
    container.dispose();
    container = create(saved: SavedQueue(Queue.empty.add([a, b]), at));
    disconnect();
    container.read(queueProvider);
    unawaited(playback().resume());
    await _until(waiting);
    expect(current()!.position, at);
    reconnect();
    await _until(playing);
    expect(backend.calls, contains('seek ${at.inMilliseconds}'));
  });

  test('a stall with the network gone waits too', () async {
    await queue().add([a, b]);
    await _until(playing);
    disconnect();
    backend.emit(
      backend.state.copyWith(
        position: at,
        status: AudioBackendStatus.buffering,
      ),
    );
    await _until(waiting);
    expect(current()!.track, a);
    expect(current()!.position, at);
  });

  test('with a network, a track whose URL is broken is skipped as before, and '
      'retrying goes on from where it was', () async {
    await queue().add([a]);
    await _until(playing);
    backend
      ..emit(backend.state.copyWith(position: at))
      ..emit(
        backend.state.copyWith(
          status: AudioBackendStatus.failed,
          error: () => const AudioBackendError(
            NetworkError(),
            'status 403',
            worthReopening: false,
          ),
        ),
      );
    await _until(() => current()!.status == PlaybackStatus.failed);
    expect(current()!.position, at);
    expect(container.read(playbackFailureProvider)!.state.position, at);

    backend.calls.clear();
    await playback().resume();
    expect(playing(), isTrue);
    expect(backend.calls, contains('seek ${at.inMilliseconds}'));
  });

  test('the backend asking for a new URL without a network is told so, and the '
      'source is not asked', () async {
    await playback().play(a);
    final asked = asks;
    disconnect();
    await expectLater(backend.renews.last!(), throwsA(isA<NetworkAway>()));
    expect(asks, asked);
    reconnect();
    expect((await backend.renews.last!()).url.path, '/a.m4a');
  });

  test('a server that refuses means there is a network: no handshake decides '
      'otherwise', () async {
    await playback().play(a);
    network
      ..up =
          false // 握手連不上，伺服器卻回了 403。
      ..asked.clear();
    final asked = asks;

    expect((await backend.renews.last!(refused: true)).url.path, '/a.m4a');
    expect(asks, asked + 1);

    backend.emit(
      backend.state.copyWith(
        status: AudioBackendStatus.failed,
        error: () => const AudioBackendError(
          NetworkError(),
          'status 403',
          worthReopening: false,
          refused: true,
        ),
      ),
    );
    await _until(() => current()!.status == PlaybackStatus.failed);
    expect(network.asked, isEmpty);
  });

  test('waiting asks the system for background time; when it runs out, it '
      'pauses where it was', () async {
    await runDry();
    expect(background.calls, ['begin']);
    background.expire!();
    expect(current()!.status, PlaybackStatus.paused);
    expect(current()!.position, at);
    expect(background.calls, ['begin', 'end']);
    reconnect();
    await settle();
    expect(current()!.status, PlaybackStatus.paused);
  });

  test('a track that waits for the network counts as heard only once it '
      'sounds, and going on after a break is the same play', () async {
    disconnect();
    unawaited(queue().playTemporarily(a));
    await _until(waiting);
    await settle();
    expect(recorded, isEmpty);

    reconnect();
    await _until(playing);
    expect(recorded, ['a']);

    disconnect();
    backend.emit(
      backend.state.copyWith(
        status: AudioBackendStatus.failed,
        playing: false,
        error: () => const AudioBackendError.networkAway(),
      ),
    );
    await _until(waiting);
    await playback().pause();
    reconnect();
    await playback().resume();
    await _until(playing);
    expect(recorded, ['a']);
  });
}

class _FakeBackgroundTime implements BackgroundTime {
  final calls = <String>[];
  void Function()? expire;

  @override
  void begin(void Function() onExpired) {
    calls.add('begin');
    expire = onExpired;
  }

  @override
  void end() => calls.add('end');
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 8));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('until');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
