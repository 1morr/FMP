import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/relay/stream_relay.dart';
import 'package:fmp/playback/backends/relay/upstream.dart';
import 'package:fmp/playback/backends/relayed_backend.dart';

import '../support/fake_audio_backend.dart';
import '../support/fake_cdn.dart';
import '../support/fragmented_mp4.dart';
import '../support/no_network.dart';

/// 音訊後端那一層，不靠畫面與真的播放器：轉送是真的，CDN 是 [FakeCdn]，
/// 播放器是 [FakeAudioBackend]。
void main() {
  installNoNetworkGuard(allowLoopback: true);

  final file = FragmentedMp4(fragments: 6); // 約 30 秒
  late FakeCdn cdn;
  late StreamRelay relay;
  late List<FakeAudioBackend> players;
  late RelayedBackend backend;
  late List<AudioBackendState> seen;
  late void Function(FakeAudioBackend player) prepare;

  RelayedBackend create({bool replacePlayers = true}) {
    relay = StreamRelay(
      hls: true,
      timings: const RelayTimings(
        answer: Duration(milliseconds: 150),
        retryEvery: Duration(milliseconds: 20),
        giveUp: Duration(milliseconds: 400),
        awayEvery: Duration(milliseconds: 20),
      ),
    );
    final created = RelayedBackend(
      relay: relay,
      replacePlayers: replacePlayers,
      createPlayer: () {
        final player = FakeAudioBackend()..loadedDuration = null;
        prepare(player);
        players.add(player);
        return player;
      },
    );
    created.states.listen(seen.add);
    return created;
  }

  AudioStream stream(String query) =>
      AudioStream(url: cdn.url(query), segmentBase: file.segmentBase);

  setUp(() async {
    players = [];
    seen = [];
    prepare = (_) {};
    cdn = await FakeCdn.start(file.bytes);
    backend = create();
  });
  tearDown(() async {
    for (final player in players) {
      if (player.holdLoad case final hold? when !hold.isCompleted) {
        hold.complete();
      }
    }
    await backend.dispose();
    await cdn.close();
  });

  Future<void> until(bool Function() done) async {
    final watch = Stopwatch()..start();
    while (!done()) {
      if (watch.elapsed > const Duration(seconds: 5)) {
        fail('timed out at ${backend.state}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// 播放器向轉送要 [local] 的第 [index] 段，回傳大小。
  Future<int> readPart(AudioStream local, int index) async {
    final client = HttpClient();
    try {
      final url = local.url.resolve('$index.m4s');
      final response = await (await client.getUrl(url)).close();
      return await response.fold<int>(0, (n, chunk) => n + chunk.length);
    } finally {
      client.close(force: true);
    }
  }

  test('the player only sees a local URL; the caller sees its own stream '
      'and the length from the index', () async {
    final a = stream('sig=x');
    await backend.load(a);
    await backend.play();

    final local = players.single.loaded.single;
    expect(local.url.host, '127.0.0.1');
    expect(local.url.port, isNot(cdn.url().port));
    expect(local.headers, isEmpty);
    expect(identical(backend.state.stream, a), isTrue);
    expect(backend.state.duration!.inSeconds, 30);
    expect(backend.state.playing, isTrue);
  });

  test('a player stuck opening a stream does not hold up the next one: a '
      'new player takes over', () async {
    prepare = (player) {
      if (players.isEmpty) player.holdLoad = Completer();
    };
    final stuck = stream('a');
    unawaited(backend.load(stuck));
    await until(() => players.isNotEmpty && players[0].loaded.isNotEmpty);

    final b = stream('b');
    await backend.load(b);
    await backend.play();

    expect(players, hasLength(2));
    expect(identical(backend.state.stream, b), isTrue);
    expect(backend.state.status, AudioBackendStatus.ready);
    await until(() => players[0].disposed);
    // 舊的之後才開好也不算數。
    players[0].holdLoad!.complete();
    await pumpEventQueue();
    expect(identical(backend.state.stream, b), isTrue);
  });

  test('the volume reaches every player before it loads, also a new one that '
      'takes over a broken one', () async {
    await backend.setVolume(.2);
    await backend.load(stream('a'));
    expect(players[0].gainsAtLoad, [.2]);
    await backend.setVolume(.1);
    expect(players[0].gain, .1);
    players[0].emit(
      players[0].state.copyWith(
        status: AudioBackendStatus.failed,
        error: () => const AudioBackendError(Unsupported(), 'x'),
      ),
    );
    await backend.load(stream('b'));
    expect(players, hasLength(2));
    expect(players[1].gainsAtLoad, [.1]);
  });

  test('a player that failed is replaced by the next load', () async {
    await backend.load(stream('a'));
    players[0].emit(
      players[0].state.copyWith(
        status: AudioBackendStatus.failed,
        error: () => const AudioBackendError(Unsupported(), 'x'),
      ),
    );
    expect(backend.state.status, AudioBackendStatus.failed);
    expect(backend.state.error!.worthReopening, isTrue);

    await backend.load(stream('b'));
    expect(players, hasLength(2));
    expect(backend.state.status, AudioBackendStatus.ready);
  });

  test('a player that wanted to play but stayed silent is replaced', () async {
    await backend.load(stream('a'));
    await backend.play();
    players[0].emit(
      players[0].state.copyWith(status: AudioBackendStatus.buffering),
    );
    await backend.load(stream('b'));
    expect(players, hasLength(2));
  });

  test('on Windows the same player is used again (fact W5)', () async {
    await backend.dispose();
    backend = create(replacePlayers: false);
    await backend.load(stream('a'));
    players[0].emit(
      players[0].state.copyWith(status: AudioBackendStatus.failed),
    );
    await backend.load(stream('b'));
    expect(players, hasLength(1));
    expect(players.single.disposed, isFalse);
    expect(backend.state.status, AudioBackendStatus.ready);
  });

  test('a stream the CDN refuses fails to load, once', () async {
    cdn.behave = (_) => const CdnReply(status: 403);
    await expectLater(
      backend.load(stream('a')),
      throwsA(isA<AudioBackendError>()),
    );
    await pumpEventQueue();
    expect(
      seen.where((s) => s.status == AudioBackendStatus.failed),
      hasLength(1),
    );
    expect(players, isEmpty);
  });

  test('when the stream breaks midway, what is buffered still plays; it '
      'fails when the player runs dry', () async {
    await backend.load(stream('a'));
    await backend.play();
    cdn.behave = (_) => const CdnReply(status: 403);
    readPart(players[0].loaded.last, 3).ignore();
    await until(() => cdn.requests.length > 1);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(backend.state.status, AudioBackendStatus.ready);

    players[0].emit(
      players[0].state.copyWith(
        status: AudioBackendStatus.buffering,
        position: const Duration(seconds: 14),
      ),
    );
    expect(backend.state.status, AudioBackendStatus.failed);
    expect(backend.state.position, const Duration(seconds: 14));
    expect(players[0].calls.last, 'pause');
  });

  group('without a network', () {
    var checks = 0;
    Future<AudioStream> away({
      bool refused = false,
      bool denied = false,
    }) async {
      checks++;
      throw const NetworkAway();
    }

    void disconnect() => cdn.behave = (_) => const CdnReply(cutAfter: 0);
    void dry() => players.last.emit(
      players.last.state.copyWith(
        status: AudioBackendStatus.buffering,
        position: const Duration(seconds: 14),
      ),
    );

    setUp(() => checks = 0);

    test('the relay tries while there is sound; when the player runs dry it '
        'says so once and nothing is tried any more', () async {
      await backend.load(stream('a'), renew: away);
      await backend.play();
      await backend.preload(stream('b'), renew: away);
      disconnect();
      readPart(players[0].loaded.last, 3).ignore();
      readPart(players[0].preloads.last!, 0).ignore();
      await until(() => checks > 5);
      expect(backend.state.status, AudioBackendStatus.ready);

      dry();
      await until(() => backend.state.status == AudioBackendStatus.failed);
      expect(backend.state.error!.networkAway, isTrue);
      expect(backend.state.position, const Duration(seconds: 14));

      // 之後只有呼叫端在等：兩層不會同時重試。
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final (asked, checked) = (cdn.requests.length, checks);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect((cdn.requests.length, checks), (asked, checked));
    });

    test('a moment of buffering is not running dry', () async {
      await backend.load(stream('a'), renew: away);
      await backend.play();
      disconnect();
      readPart(players[0].loaded.last, 3).ignore();
      await until(() => checks > 1);
      dry();
      players[0].emit(
        players[0].state.copyWith(status: AudioBackendStatus.ready),
      );
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(backend.state.status, AudioBackendStatus.ready);
    });

    test('paused, nothing is tried; playing on runs dry later', () async {
      await backend.load(stream('a'), renew: away);
      await backend.play();
      await backend.pause();
      disconnect();
      readPart(players[0].loaded.last, 3).ignore();
      await until(() => checks > 0);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final checked = checks;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(checks, checked);
      expect(backend.state.status, AudioBackendStatus.ready);
      await backend.play();
      dry();
      await until(() => backend.state.status == AudioBackendStatus.failed);
      expect(backend.state.error!.networkAway, isTrue);
    });

    test('the preload the player already has can still take over', () async {
      final b = stream('b');
      await backend.load(stream('a'), renew: away);
      await backend.play();
      await backend.preload(b, renew: away);
      disconnect();
      readPart(players[0].loaded.last, 3).ignore();
      await until(() => checks > 0);
      dry();
      await until(() => backend.state.status == AudioBackendStatus.failed);

      await backend.load(b, renew: away);
      await backend.play();
      expect(players, hasLength(1));
      expect(players[0].calls, contains('switch'));
      expect(backend.state.status, AudioBackendStatus.ready);
      expect(identical(backend.state.stream, b), isTrue);
      dry();
      await until(() => backend.state.status == AudioBackendStatus.failed);
      expect(backend.state.error!.networkAway, isTrue);
    });

    test('opening the same track afterwards uses a new player', () async {
      await backend.load(stream('a'), renew: away);
      await backend.play();
      disconnect();
      readPart(players[0].loaded.last, 3).ignore();
      await until(() => checks > 0);
      dry();
      await until(() => backend.state.status == AudioBackendStatus.failed);
      cdn.behave = (_) => const CdnReply();
      await backend.load(stream('a'), renew: away);
      await backend.play();
      expect(players, hasLength(2));
      expect(backend.state.status, AudioBackendStatus.ready);
    });

    test('a stream that cannot be opened says why', () async {
      disconnect();
      await expectLater(
        backend.load(stream('a'), renew: away),
        throwsA(
          isA<AudioBackendError>().having(
            (e) => e.networkAway,
            'networkAway',
            isTrue,
          ),
        ),
      );
    });
  });

  test('a player that has finished is not given another stream: it would '
      'start it by itself (ISSUES 25)', () async {
    await backend.load(stream('a'));
    await backend.play();
    final opening = backend.preload(stream('b')); // 還在開的時候播完。
    players[0]
      ..emit(players[0].state.copyWith(position: const Duration(seconds: 30)))
      ..emit(players[0].state.copyWith(status: AudioBackendStatus.completed));
    await opening;
    await backend.preload(stream('c'));
    expect(players[0].preloads.whereType<AudioStream>(), isEmpty);

    // 輪到它時照常開。
    final d = stream('d');
    await backend.load(d);
    await backend.play();
    expect(identical(backend.state.stream, d), isTrue);
    expect(backend.state.status, AudioBackendStatus.ready);
  });

  test('a player that says it finished far from the end has failed', () async {
    await backend.load(stream('a'));
    await backend.play();
    players[0].emit(
      players[0].state.copyWith(position: const Duration(seconds: 9)),
    );
    players[0].emit(
      players[0].state.copyWith(status: AudioBackendStatus.completed),
    );
    expect(backend.state.status, AudioBackendStatus.failed);
    expect(
      seen.map((s) => s.status),
      isNot(contains(AudioBackendStatus.completed)),
    );
  });

  test('the preloaded stream takes over by itself, and loading it then '
      'changes nothing', () async {
    final a = stream('a');
    final b = stream('b');
    await backend.load(a);
    await backend.play();
    await backend.preload(b);
    players[0].emit(
      players[0].state.copyWith(position: const Duration(seconds: 30)),
    );
    await pumpEventQueue();
    seen.clear();
    players[0].advance();
    await pumpEventQueue();

    expect(identical(seen.first.stream, a), isTrue);
    expect(seen.first.status, AudioBackendStatus.completed);
    expect(identical(backend.state.stream, b), isTrue);
    expect(backend.state.playing, isTrue);
    await backend.load(b);
    expect(players[0].loaded, hasLength(1));
    expect(await readPart(players[0].preloads.last!, 0), greaterThan(0));
  });

  test('loading the preloaded stream switches to it without reading its '
      'index again', () async {
    final b = stream('b');
    await backend.load(stream('a'));
    await backend.play();
    await backend.preload(b);
    final asked = cdn.requests.length;
    await backend.load(b);
    expect(players.single.calls, contains('switch'));
    expect(cdn.requests, hasLength(asked));
    expect(identical(backend.state.stream, b), isTrue);
  });

  test('next pressed while the preload is still being handed to the player: '
      'that track is opened afresh and plays', () async {
    final b = stream('b');
    await backend.load(stream('a'));
    await backend.play();
    final handing = players[0].holdPreload = Completer<void>();
    final preloading = backend.preload(b);
    await until(() => players[0].preloads.isNotEmpty);

    await backend.load(b);
    await backend.play();
    handing.complete();
    await preloading;

    expect(identical(backend.state.stream, b), isTrue);
    expect(backend.state.status, AudioBackendStatus.ready);
    expect(backend.state.playing, isTrue);
    // 播放器還沒收下的那條不能拿來換過去。
    expect(
      identical(players[0].loaded.last, players[0].preloads.single),
      isFalse,
    );
    expect(await readPart(players[0].loaded.last, 0), greaterThan(0));
  });

  test('a preload that breaks before its turn is taken off the player '
      'quietly, and opened afresh when its turn comes', () async {
    final b = stream('b');
    await backend.load(stream('a'));
    await backend.play();
    await backend.preload(b);
    cdn.behave = (_) => const CdnReply(status: 403);
    readPart(players[0].preloads.last!, 0).ignore();
    await until(() => players[0].preloads.last == null);
    expect(backend.state.status, AudioBackendStatus.ready);

    cdn.behave = (_) => const CdnReply();
    await backend.load(b);
    expect(backend.state.status, AudioBackendStatus.ready);
  });

  test('pausing right after playing wins', () async {
    await backend.load(stream('a'));
    final playing = backend.play();
    await backend.pause();
    await playing;
    expect(players[0].calls, isNot(contains('play')));
  });

  test('playing after the relay had to move says the player needs opening '
      'again', () async {
    await backend.load(stream('a'));
    final port = players[0].loaded.single.url.port;
    await relay.breakForTest();
    final thief = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    addTearDown(thief.close);
    await backend.play();
    expect(backend.state.status, AudioBackendStatus.failed);
    expect(backend.state.error!.worthReopening, isTrue);
    await backend.load(stream('a'));
    expect(players.last.loaded.last.url.port, isNot(port));
  });
}
