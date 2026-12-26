// 暫停後 App 到背景一陣子、轉送的監聽 socket 死掉，再按播放。放到
// app/integration_test/background_run.dart 再跑（CDN 是 memory_cdn.dart）；
// 切到背景與切回來由 background.sh 看著輸出做。
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/relayed_backend.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  test('resume after the app sat in the background', () async {
    // ignore: avoid_print
    void say(String s) => print('MEASURE $s');
    final dir = Directory.systemTemp.createTempSync('fmp_bg_');
    final log = await Log.open(dir, minimumLevel: LogLevel.debug);
    final backend = createAudioBackend(log);
    Future<void> sounding(String what) async {
      final watch = Stopwatch()..start();
      final from = backend.state.position;
      while (backend.state.position < from + const Duration(seconds: 1)) {
        if (watch.elapsed > const Duration(seconds: 15)) fail('$what: ${backend.state}');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      say('$what: 1 s of sound after ${watch.elapsedMilliseconds} ms, from $from');
    }

    await backend.load(
      AudioStream(
        url: Uri.parse('http://127.0.0.1:${const String.fromEnvironment('CDN')}/a.m4s'),
        segmentBase: SegmentBase(
          initialization: ByteRange.parse(const String.fromEnvironment('INIT')),
          index: ByteRange.parse(const String.fromEnvironment('INDEX')),
        ),
      ),
    );
    await backend.play();
    await sounding('start');
    await backend.pause();

    if (Platform.isIOS) {
      say('GO BACKGROUND');
      final states = <AppLifecycleState>[];
      final life = AppLifecycleListener(onStateChange: states.add);
      var last = DateTime.now(), longest = Duration.zero;
      final limit = DateTime.now().add(const Duration(seconds: 80));
      while (!(states.contains(AppLifecycleState.paused) &&
          states.last == AppLifecycleState.resumed)) {
        if (DateTime.now().isAfter(limit)) fail('never came back: $states');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final now = DateTime.now();
        if (now.difference(last) > longest) longest = now.difference(last);
        last = now;
      }
      life.dispose();
      say('back; the app was frozen for ${longest.inMilliseconds} ms at most');
      await backend.seek(const Duration(hours: 5));
      await backend.play();
      await sounding('resumed after the background');
      await backend.pause();
    }

    await (backend as RelayedBackend).relay.breakForTest();
    await backend.seek(const Duration(hours: 9)).timeout(const Duration(seconds: 2), onTimeout: () {});
    await backend.play();
    if (backend.state.status == AudioBackendStatus.failed) say('player failed: ${backend.state.error}');
    await sounding('resumed after the listening socket died');
    await backend.dispose();
    await log.close();
    say('log: ${File('${dir.path}/${Log.fileName}').readAsLinesSync().map((l) => l.substring(l.indexOf(' ') + 1)).join(' | ')}');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
