// 播 14 小時的長片時 App 的記憶體。放到 app/integration_test/memory_run.dart 再跑：
//   flutter test integration_test/memory_run.dart -d macos --dart-define=CDN=<埠>
//     --dart-define=INIT=<init> --dart-define=INDEX=<index>
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  test('memory while playing a 14 hour stream', () async {
    const base = 'http://127.0.0.1:${String.fromEnvironment('CDN')}';
    final dir = Directory.systemTemp.createTempSync('fmp_mem_');
    final log = await Log.open(dir, minimumLevel: LogLevel.debug);
    final backend = createAudioBackend(log);
    final client = HttpClient();
    Future<void> report(String what) async {
      final r = await (await client.getUrl(Uri.parse('$base/sent'))).close();
      final sent = int.parse(String.fromCharCodes(await r.expand((c) => c).toList()));
      // ignore: avoid_print
      print(
        'MEASURE rss $what: ${ProcessInfo.currentRss ~/ 1048576} MB, '
        'cdn sent ${sent ~/ 1048576} MB, at ${backend.state.position.inSeconds}s '
        '${backend.state.status.name}',
      );
    }

    await report('before');
    await backend.load(
      AudioStream(
        url: Uri.parse('$base/a.m4s'),
        segmentBase: SegmentBase(
          initialization: ByteRange.parse(const String.fromEnvironment('INIT')),
          index: ByteRange.parse(const String.fromEnvironment('INDEX')),
        ),
      ),
    );
    await backend.play();
    for (var i = 1; i <= 3; i++) {
      await Future<void>.delayed(const Duration(seconds: 8));
      await report('playing ${i * 8}s');
    }
    for (final hour in [3, 9, 13]) {
      await backend.seek(Duration(hours: hour));
      await Future<void>.delayed(const Duration(seconds: 6));
      await report('after seek to ${hour}h');
    }
    client.close(force: true);
    await backend.dispose();
    await log.close();
  }, timeout: const Timeout(Duration(seconds: 100)));
}
