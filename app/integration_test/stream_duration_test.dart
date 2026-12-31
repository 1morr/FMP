import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/fake_cdn.dart';
import '../test/support/fragmented_mp4.dart';
import '../test/support/local_audio_server.dart';
import '../test/support/no_network.dart';

/// 這個平台的音訊後端回報的長度與 seek（票 06b）。零聯網：音訊由本機的
/// [LocalAudioServer] 提供。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  installNoNetworkGuard(allowLoopback: true);

  late Directory logDir;
  late Log log;
  late AudioBackend backend;
  final servers = <LocalAudioServer>[];

  Future<void> setUpBackend() async {
    logDir = Directory.systemTemp.createTempSync('fmp_it_duration_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    backend = createAudioBackend(log);
  }

  tearDown(() async {
    await backend.dispose();
    for (final s in servers) {
      await s.close();
    }
    servers.clear();
    await log.close();
  });

  Future<void> until(
    bool Function(AudioBackendState) done, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (done(backend.state)) return;
    try {
      await backend.states.firstWhere(done).timeout(timeout);
    } on TimeoutException {
      fail('timed out after $timeout at ${backend.state}');
    }
  }

  bool playingPast(AudioBackendState s, Duration position) =>
      s.status == AudioBackendStatus.ready && s.position > position;

  testWidgets('loading the next stream never reports the previous length', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await setUpBackend();
      final short = await LocalAudioServer.start(
        length: const Duration(seconds: 20),
      );
      final long = await LocalAudioServer.start(
        length: const Duration(seconds: 45),
      );
      servers.addAll([short, long]);

      await backend.load(AudioStream(url: short.url()));
      await backend.play();
      await until((s) => playingPast(s, const Duration(milliseconds: 500)));
      final seen = <AudioBackendState>[];
      final subscription = backend.states.listen(seen.add);
      final loading = backend.load(AudioStream(url: long.url()));
      seen.add(backend.state);
      await loading;
      await backend.play();
      await until((s) => playingPast(s, const Duration(milliseconds: 500)));
      await subscription.cancel();

      expect(
        seen.where((s) => s.duration?.inSeconds == 20),
        isEmpty,
        reason: seen.join('\n'),
      );
      expect(backend.state.duration?.inSeconds, 45);
    });
  });

  testWidgets('a stream whose index cannot be read still plays from its URL', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final cdn = await LocalAudioServer.start(
        length: const Duration(seconds: 30),
      );
      servers.add(cdn);
      await setUpBackend();

      await backend.load(
        AudioStream(
          url: cdn.url(),
          segmentBase: const SegmentBase(
            initialization: ByteRange(0, 43),
            index: ByteRange(44, 99),
          ),
        ),
      );
      await backend.play();
      await until((s) => playingPast(s, const Duration(milliseconds: 500)));

      expect(backend.state.duration?.inSeconds, 30);
      await log.close();
      final written = File('${logDir.path}/${Log.fileName}').readAsStringSync();
      // 只有 Apple 平台走 HLS 包裝（ADR 0040），包不了才寫這一筆。
      expect(
        written.contains('Playing the stream without HLS'),
        Platform.isIOS || Platform.isMacOS,
      );
      log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    });
  });

  testWidgets('a CDN that drops long responses midway cuts neither the length '
      'nor playback', (tester) async {
    await tester.runAsync(() async {
      // 1 小時、約 8 MB 的單檔 fragmented MP4，像 B 站的音訊軌。CDN 每個回應
      // 傳 256 KB 就斷線：AVPlayer 直接播會把長度截在幾分鐘、播到那裡就結束
      // （事實 M14），走 HLS 包裝就不會（ADR 0040）。
      final file = FragmentedMp4(fragments: 720);
      final cdn = await LocalAudioServer.start(
        body: file.bytes,
        contentType: ContentType('video', 'mp4'),
        name: 'audio.m4s',
        requiredHeaders: {'Referer': 'https://www.example.com'},
        cutAfterBytes: 256 * 1024,
      );
      servers.add(cdn);
      await setUpBackend();

      await backend.load(
        AudioStream(
          url: cdn.url(),
          headers: const {'Referer': 'https://www.example.com'},
          segmentBase: file.segmentBase,
        ),
      );
      // 載入完就知道長度。
      expect(
        (backend.state.duration! - file.duration).abs(),
        lessThan(const Duration(seconds: 2)),
        reason: '${backend.state}',
      );
      await backend.play();
      await until((s) => playingPast(s, const Duration(milliseconds: 500)));

      const target = Duration(minutes: 50);
      await backend.seek(target);
      await until(
        (s) => playingPast(s, target + const Duration(seconds: 2)),
        timeout: const Duration(seconds: 30),
      );
      expect(backend.state.status, isNot(AudioBackendStatus.completed));
    });
  });

  testWidgets('while the CDN gives nothing, the player says it is waiting and '
      'the position stands still; then it goes on from there', (tester) async {
    await tester.runAsync(() async {
      // 60 秒，每段約 5 秒；第 4 段起先不給。
      final file = FragmentedMp4(fragments: 12);
      final cdn = await FakeCdn.start(file.bytes);
      addTearDown(cdn.close);
      final held = file.bytes.length ~/ 3;
      var holding = true;
      cdn.behave = (request) {
        final range = request.headers.value('range')!;
        final start = int.parse(RegExp(r'(\d+)-').firstMatch(range)![1]!);
        if (!holding) return const CdnReply();
        return start >= held
            ? const CdnReply(hang: true)
            : CdnReply(cutAfter: held - start);
      };
      await setUpBackend();
      await backend.load(
        AudioStream(url: cdn.url(), segmentBase: file.segmentBase),
      );
      await backend.play();
      await until((s) => playingPast(s, const Duration(milliseconds: 500)));
      // 拿得到的只有前 20 秒：跳到快沒有的地方。
      await backend.seek(const Duration(seconds: 13));
      // 跳過去的那一下也會緩衝（Windows 的 mpv），接著還有幾秒可以播：緩衝了
      // 兩秒、位置也沒動，才是沒有資料。
      late Duration dry;
      final watch = Stopwatch()..start();
      while (true) {
        await until(
          (s) => s.status == AudioBackendStatus.buffering && s.playing,
        );
        dry = backend.state.position;
        await Future<void>.delayed(const Duration(seconds: 2));
        final now = backend.state;
        if (now.status == AudioBackendStatus.buffering &&
            now.playing &&
            now.position - dry < const Duration(milliseconds: 300)) {
          break;
        }
        expect(
          watch.elapsed,
          lessThan(const Duration(seconds: 20)),
          reason: '一直沒有停在那裡等：$now',
        );
      }
      expect(dry, lessThan(const Duration(seconds: 21)));

      holding = false;
      await until((s) => playingPast(s, dry + const Duration(seconds: 2)));
      expect(
        backend.state.position,
        lessThan(dry + const Duration(seconds: 5)),
      );
    });
  });
}
