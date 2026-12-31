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

    test('dragged to the very end again it ends again, and dragged back it '
        'sounds', () async {
      for (var i = 0; i < 3; i++) {
        seen.clear();
        await backend.seek(backend.state.duration!);
        // 跳過去時還報著上一次的播完：先離開它，再播完，才是這一次的。
        await until(
          () =>
              seen.any((s) => s.status != AudioBackendStatus.completed) &&
              backend.state.status == AudioBackendStatus.completed,
        );
      }
      await backend.seek(const Duration(seconds: 1));
      await until(
        () =>
            backend.state.playing &&
            backend.state.status == AudioBackendStatus.ready &&
            backend.state.position > const Duration(seconds: 2),
      );
    });

    test('dragged to the very end while paused, play ends it', () async {
      await backend.pause();
      await backend.seek(backend.state.duration!);
      await until(() => backend.state.status != AudioBackendStatus.completed);
      await backend.play();
      await until(() => backend.state.status == AudioBackendStatus.completed);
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

  test('removing the current one while paused, and after the end, stays quiet '
      'at the next one', () async {
    final songs = [
      for (final (i, seconds) in [30, 8, 30].indexed)
        Song('BV1ab411c7z$i', seconds),
    ];
    final w = await World.start(songs);
    addTearDown(w.close);
    w.play(songs);
    await w.sounding(0, from: const Duration(seconds: 2));
    final container = containerOf(w.slice);
    final queue = container.read(queueProvider.notifier);
    final player = container.read(playbackProvider.notifier);
    PlaybackState playback() => container.read(playbackProvider)!;

    /// 停在 [song] 的開頭 3 秒都沒動；真的播放器也沒有出聲。
    Future<void> quietAt(Song song) async {
      final backend = container.read(audioBackendProvider);
      await w.wait(500); // 暫停送到播放器。
      final before = backend.state.position;
      await w.wait(3000);
      expect(playback().track.ref.trackId, song.id);
      expect(playback().status, PlaybackStatus.paused);
      expect(playback().position, Duration.zero);
      expect(backend.state.playing, isFalse);
      expect(backend.state.position, before);
    }

    Future<void> playFromTheStart(Song song) async {
      await player.playPause();
      await w.until(
        () =>
            playback().track.ref.trackId == song.id &&
            playback().status == PlaybackStatus.playing,
        '${song.id} 出聲',
      );
      expect(playback().position.inSeconds, lessThan(3));
    }

    await player.pause();
    await queue.remove(0);
    await quietAt(songs[1]);
    await playFromTheStart(songs[1]);

    // 播到最後一首播完，再加歌、移除播完的那首。
    await queue.remove(1);
    await w.until(
      () => playback().status == PlaybackStatus.completed,
      '播完',
      seconds: 20,
    );
    await queue.add([
      Track(
        ref: TrackRef(pluginId: 'bilibili', trackId: songs[2].id),
        title: 'c',
        author: 'A',
      ),
    ]);
    await queue.remove(0);
    await quietAt(songs[2]);
    await playFromTheStart(songs[2]);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('after the end: shuffling stays quiet, dragging to the very end ends '
      'again, play starts over and goes on to the added one', () async {
    final songs = [Song('BV1ab411c7w1', 10), Song('BV1ab411c7w2', 30)];
    final w = await World.start(songs);
    addTearDown(w.close);
    w.play([songs[0]]);
    await w.until(() => w.s.status == SliceStatus.ended, '播完', seconds: 30);
    final container = containerOf(w.slice);
    final queue = container.read(queueProvider.notifier);
    final player = container.read(playbackProvider.notifier);
    final backend = container.read(audioBackendProvider);
    PlaybackState playback() => container.read(playbackProvider)!;

    /// 真的播放器停下來、兩秒都沒動，畫面還是播完。Windows 報播完時裝置裡還有
    /// 約 0.2 秒的聲音，位置會走到底才停：只准多走這一點。
    Future<void> quiet() async {
      final ended = backend.state.position;
      var last = ended;
      final still = Stopwatch()..start();
      await w.until(
        () {
          final now = backend.state.position;
          if (now != last) still.reset();
          last = now;
          return still.elapsed >= const Duration(seconds: 2);
        },
        '播放器停下來',
        seconds: 10,
      );
      expect(playback().status, PlaybackStatus.completed);
      expect((last - ended).inMilliseconds.abs(), lessThan(500));
    }

    queue.toggleShuffle();
    await quiet();
    // 拖動後畫面要等播放器真的又播完，才會再說播完。
    await player.seek(const Duration(seconds: 10));
    await w.until(
      () => playback().status == PlaybackStatus.completed,
      '拖到最尾後播完',
    );
    await quiet();
    // 再拖到最尾一次仍是播完；再拖回中間要出聲。
    await player.seek(playback().duration!);
    await w.until(
      () => playback().status == PlaybackStatus.completed,
      '再拖到最尾後播完',
    );
    await quiet();
    await player.seek(const Duration(seconds: 5));
    await w.until(
      () =>
          playback().status == PlaybackStatus.playing &&
          backend.state.position > const Duration(seconds: 6),
      '拖回中間後出聲',
    );
    await w.until(
      () => playback().status == PlaybackStatus.completed,
      '又播完',
      seconds: 15,
    );

    queue.toggleShuffle();
    await queue.add([_track(songs[1])]);
    await quiet();
    await player.playPause();
    await w.sounding(0);
    expect(playback().position.inSeconds, lessThan(3));
    await w.until(
      () =>
          playback().track.ref.trackId == songs[1].id &&
          playback().status == PlaybackStatus.playing,
      '${songs[1].id} 出聲',
      seconds: 15,
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  // 播完的前後 0.3 秒加歌：不是停著不出聲，就是接到新的那首，畫面和聲音一致。
  for (final offset in [-300, -100, 0, 100, 300]) {
    test('adding a song $offset ms around the end: the screen and the sound '
        'agree', () async {
      final songs = [Song('BV1ab411c7v1', 10), Song('BV1ab411c7v2', 30)];
      final w = await World.start(songs);
      addTearDown(w.close);
      w.play([songs[0]]);
      await w.sounding(0);
      final container = containerOf(w.slice);
      final backend = container.read(audioBackendProvider);
      PlaybackState playback() => container.read(playbackProvider)!;
      final length = playback().duration!;
      await container
          .read(playbackProvider.notifier)
          .seek(length - const Duration(seconds: 3));
      await w.sounding(0);
      final left = length - playback().position;
      await w.wait(left.inMilliseconds + offset);
      await container.read(queueProvider.notifier).add([_track(songs[1])]);
      await w.wait(2500);

      final before = backend.state.position;
      await w.wait(1000);
      final moved = backend.state.position != before;
      final now = playback();
      if (now.status == PlaybackStatus.completed) {
        expect(now.track.ref.trackId, songs[0].id);
        expect(moved, isFalse, reason: '畫面停著，播放器還在走：$now');
      } else {
        expect(now.status, PlaybackStatus.playing);
        expect(now.track.ref.trackId, songs[1].id);
        expect(moved, isTrue, reason: '畫面在播，播放器沒有走：$now');
      }
    }, timeout: const Timeout(Duration(minutes: 1)));
  }
}

Track _track(Song song) => Track(
  ref: TrackRef(pluginId: 'bilibili', trackId: song.id),
  title: song.id,
  author: 'A',
  duration: Duration(seconds: song.seconds),
);
