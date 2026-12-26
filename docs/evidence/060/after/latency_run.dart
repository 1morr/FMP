// 有延遲時，長片開始載入到出聲、按下一首到出聲。放到 app/integration_test/latency_run.dart 跑。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  test('latency', () async {
    const base = 'http://127.0.0.1:${String.fromEnvironment('CDN')}';
    final log = await Log.open(Directory.systemTemp.createTempSync('fmp_lat_'), minimumLevel: LogLevel.debug);
    final client = HttpClient();
    Future<void> requests(String what) async {
      final r = await (await client.getUrl(Uri.parse('$base/log'))).close();
      final text = String.fromCharCodes(await r.expand((c) => c).toList());
      // ignore: avoid_print
      print('REQ $what\n${text.split('\n').take(14).join('\n')}');
    }

    for (var round = 1; round <= 2; round++) {
      final backend = createAudioBackend(log);
      AudioStream stream(String name) => AudioStream(
        url: Uri.parse('$base/$name$round.m4s'),
        segmentBase: SegmentBase(
          initialization: ByteRange.parse(const String.fromEnvironment('INIT')),
          index: ByteRange.parse(const String.fromEnvironment('INDEX')),
        ),
      );
      Future<int> sound(AudioStream s) async {
        final watch = Stopwatch()..start();
        await backend.load(s);
        await backend.play();
        while (!identical(backend.state.stream, s) || backend.state.position == Duration.zero) {
          if (watch.elapsed > const Duration(seconds: 20)) fail('${backend.state}');
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return watch.elapsedMilliseconds;
      }

      await requests('reset');
      final start = await sound(stream('a'));
      await requests('start');
      final next = stream('b');
      await backend.preload(next);
      await Future<void>.delayed(const Duration(seconds: 7));
      await requests('while playing 7 s');
      final gap = await sound(next);
      await requests('next');
      // ignore: avoid_print
      print('MEASURE round $round: start $start ms, next $gap ms');
      await backend.dispose();
    }
    client.close(force: true);
    await log.close();
  }, timeout: const Timeout(Duration(seconds: 90)));
}
