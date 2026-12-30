import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_audio_backend.dart';
import '../support/fake_http.dart';
import '../support/fake_network.dart';
import '../support/fjs.dart';

/// 佇列播完之後可以做的每一種操作（ISSUES 25、決定 0151：沒有人按，就不自己
/// 出聲）。原生播放器播完後再排一首會自己接著播，[_Backend] 照著做。
void main() {
  late Directory logDir;
  late Log log;
  late PluginHost host;
  late _Backend backend;
  late ProviderContainer container;

  Track track(String id) => Track(
    ref: TrackRef(pluginId: 'songs', trackId: id),
    title: id,
    author: 'A',
  );
  final [a, b, c] = [for (final id in 'abc'.split('')) track(id)];

  ProviderContainer create({SavedQueue? saved}) => ProviderContainer(
    overrides: [
      logProvider.overrideWithValue(log),
      pluginHostProvider.overrideWith((_) => host),
      audioBackendProvider.overrideWithValue(backend),
      networkCheckProvider.overrideWithValue(FakeNetwork()),
      savedQueueProvider.overrideWithValue(saved),
    ],
    retry: (_, _) => null,
  );

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_end_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    host = PluginHost(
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
            export async function resolveStream({ trackId }) {
              return { url: 'https://cdn.example.com/' + trackId + '.m4a' };
            }
          ''',
        ),
      ],
      log: log,
      httpAdapter: FakeHttp((_) => const FakeResponse(404)),
    );
    backend = _Backend();
    container = create();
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
  bool playing(Track track) =>
      current()?.track == track && current()?.status == PlaybackStatus.playing;

  /// a、b 都播完，停在 b。
  Future<void> playToTheEnd() async {
    await queue().add([a, b]);
    await queue().playAt(1);
    await _until(() => playing(b));
    backend.advance();
    await pumpEventQueue();
    expect(current()!.status, PlaybackStatus.completed);
  }

  /// 沒有人按播放：停在播完的 b，什麼都沒有出聲。
  Future<void> staysQuiet() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(current()!.track, b);
    expect(current()!.status, PlaybackStatus.completed);
    expect(
      backend.soundingByItself,
      isEmpty,
      reason: '播放器自己接著播了 ${backend.soundingByItself}',
    );
  }

  /// 改佇列的：都不出聲；之後按播放重播 b，播完照改過的佇列走。
  for (final (name, change, after) in [
    ('adding a track', () => queue().add([c]), c),
    ('adding one to play next', () => queue().playNext([c]), c),
    ('repeating the queue', () => queue().cycleRepeat(), a),
    (
      'repeating the one track',
      () => queue()
        ..cycleRepeat()
        ..cycleRepeat(),
      b,
    ),
    ('shuffling', () => queue().toggleShuffle(), a),
    ('moving an earlier track to play next', () => queue().moveToNext(0), a),
  ]) {
    test('$name after the end stays quiet; play starts the last track over '
        'and goes on from there', () async {
      await playToTheEnd();
      change();
      await staysQuiet();

      await playback().playPause();
      await _until(() => playing(b));
      await _until(() => backend.preloaded != null);
      backend.advance();
      await _until(() => playing(after));
    });
  }

  test('a track added in the last moment, still being resolved when the last '
      'one ends, plays next', () async {
    await queue().add([a, b]);
    await queue().playAt(1);
    await _until(() => playing(b));
    unawaited(queue().add([c]));
    backend.advance();
    await _until(() => playing(c));
    expect(backend.soundingByItself, isEmpty);
  });

  test('dragging plays from there, and then what was added', () async {
    await playToTheEnd();
    await queue().add([c]);
    // 拖到一半又拖。
    unawaited(playback().seek(const Duration(seconds: 20)));
    await playback().seek(const Duration(seconds: 30));
    expect(current()!.track, b);
    backend.emit(backend.state.copyWith(status: AudioBackendStatus.ready));
    await _until(() => playing(b));
    await _until(() => backend.preloaded != null);
    backend.advance();
    await _until(() => playing(c));
  });

  test('next plays what was added; without anything it does nothing', () async {
    await playToTheEnd();
    await queue().next();
    await staysQuiet();
    await queue().add([c]);
    await queue().next();
    await _until(() => playing(c));
  });

  test('previous plays the one before', () async {
    await playToTheEnd();
    await queue().previous();
    await _until(() => playing(a));
  });

  test('clearing, then adding, plays the first one added', () async {
    await playToTheEnd();
    await queue().clear();
    await queue().add([c]);
    await _until(() => playing(c));
  });

  test(
    'a temporary track plays, then the queue starts its track over',
    () async {
      await playToTheEnd();
      await queue().playTemporarily(c);
      await _until(() => playing(c));
      await _until(() => backend.preloaded != null);
      backend.advance();
      await _until(() => playing(b));
    },
  );

  test('after a restart, adding and repeating stay quiet', () async {
    container.dispose();
    container = create(
      saved: SavedQueue(Queue.empty.add([a, b]).jumpTo(1), Duration.zero),
    );
    container.read(queueProvider);
    await queue().add([c]);
    queue().cycleRepeat();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(current()!.status, PlaybackStatus.paused);
    expect(backend.loaded, isEmpty);
  });
}

/// 播完後照舊算在播，再排一首就自己接過去（mpv 與 AVQueuePlayer 都是）。
class _Backend extends FakeAudioBackend {
  /// 沒有人叫、播放器自己接著播的。
  final soundingByItself = <String>[];

  @override
  Future<void> preload(AudioStream? stream, {RenewStream? renew}) async {
    final ended = state.status == AudioBackendStatus.completed;
    await super.preload(stream, renew: renew);
    if (ended && stream != null && state.playing) {
      soundingByItself.add(stream.url.pathSegments.last);
    }
  }
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('until');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
