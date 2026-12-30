import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/fake_cdn.dart';
import '../test/support/fragmented_mp4.dart';
import '../test/support/no_network.dart';
import 'acceptance/slice.dart';
import 'acceptance/slice_api.dart';
import 'acceptance/world.dart';

/// 一首播完、後面沒有歌之後（ISSUES 25、26）：這個平台真的播放器，假的 CDN。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  installNoNetworkGuard(allowLoopback: true);

  group('the player', () {
    final file = FragmentedMp4(fragments: 1); // 約 5 秒
    late FakeCdn cdn;
    late AudioBackend backend;
    late Log log;
    late List<AudioBackendState> seen;

    AudioStream stream(String name) =>
        AudioStream(url: cdn.url(name), segmentBase: file.segmentBase);

    Future<void> until(bool Function() done) async {
      final watch = Stopwatch()..start();
      while (!done()) {
        if (watch.elapsed > const Duration(seconds: 15)) {
          fail('timed out at ${backend.state}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    setUp(() async {
      cdn = await FakeCdn.start(file.bytes);
      log = await Log.open(
        Directory.systemTemp.createTempSync('fmp_end_'),
        minimumLevel: LogLevel.debug,
      );
      backend = createAudioBackend(log);
      seen = [];
      await backend.load(stream('a'));
      await backend.play();
      await until(() => backend.state.status == AudioBackendStatus.completed);
      backend.states.listen(seen.add);
    });
    tearDown(() async {
      await backend.dispose();
      await cdn.close();
      await log.close();
    });

    test('opens the next stream at the first try', () async {
      final b = stream('b');
      await backend.load(b);
      await backend.play();
      await until(() => backend.state.position > const Duration(seconds: 1));
      expect(identical(backend.state.stream, b), isTrue);
      expect(seen.where((s) => s.status == AudioBackendStatus.failed), isEmpty);
    });

    test('stays quiet when given another one to play after', () async {
      await backend.preload(stream('b'));
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(backend.state.status, AudioBackendStatus.completed);
      expect(
        seen.where((s) => s.stream!.url.query == 'b'),
        isEmpty,
        reason: '自己接著播了：$seen',
      );
    });
  });

  test('the queue: adding and repeating stay quiet; dragging, play and next '
      'work', () async {
    final songs = [Song('BV1ab411c7y1', 10), Song('BV1ab411c7y2', 30)];
    final w = await World.start(songs);
    addTearDown(w.close);
    w.play([songs[0]]);
    await w.until(() => w.s.status == SliceStatus.ended, '播完', seconds: 30);

    final container = containerOf(w.slice);
    final queue = container.read(queueProvider.notifier);
    PlaybackState playback() => container.read(playbackProvider)!;
    final [first, second] = [
      for (final song in songs)
        Track(
          ref: TrackRef(pluginId: 'bilibili', trackId: song.id),
          title: song.id,
          author: 'A',
          duration: Duration(seconds: song.seconds),
        ),
    ];
    final asked = w.cdn.length;
    await queue.add([second]);
    queue.cycleRepeat();
    await w.wait(3000);
    expect(playback().track.ref, first.ref);
    expect(playback().status, PlaybackStatus.completed);
    expect(w.cdn.length, asked, reason: '播完了還在抓下一首');

    Future<void> sounding(Track track) => w.until(
      () =>
          playback().track.ref == track.ref &&
          playback().status == PlaybackStatus.playing,
      '${track.title} 出聲',
      seconds: 15,
    );
    // 拖動從那裡播，不跳到加進來的那首；播完才輪到它。
    await container
        .read(playbackProvider.notifier)
        .seek(const Duration(seconds: 6));
    await w.until(() => playback().status == PlaybackStatus.playing, '拖動後出聲');
    expect(playback().track.ref, first.ref);
    expect(playback().position.inSeconds, inInclusiveRange(5, 8));
    await sounding(second);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
