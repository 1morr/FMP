// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:integration_test/integration_test.dart';
import '../test/support/fake_cdn.dart';
import '../test/support/fragmented_mp4.dart';
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  test('again', () async {
    final file = FragmentedMp4(fragments: 1);
    final cdn = await FakeCdn.start(file.bytes);
    final log = await Log.open(Directory.systemTemp.createTempSync('fmp_again_'), minimumLevel: LogLevel.debug);
    final b = createAudioBackend(log);
    final seen = <String>[];
    var left = false;
    b.states.listen((s) {
      left |= s.status != AudioBackendStatus.completed;
      seen.add('${s.status.name}/${s.playing}/${s.position.inMilliseconds}');
    });
    Future<void> w(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    await b.load(AudioStream(url: cdn.url('a'), segmentBase: file.segmentBase));
    await b.play();
    while (b.state.status != AudioBackendStatus.completed) { await w(20); }
    var never = 0;
    for (var i = 0; i < 60; i++) {
      seen.clear(); left = false;
      await b.seek(b.state.duration!);
      final t = Stopwatch()..start();
      while (!(left && b.state.status == AudioBackendStatus.completed) && t.elapsedMilliseconds < 1500) { await w(20); }
      final ok = left && b.state.status == AudioBackendStatus.completed;
      if (!ok) never++;
      if (!ok || i < 2) print('T $i left=$left now=${b.state.status.name} $seen');
      if (!ok) { await b.seek(const Duration(seconds: 3)); while (b.state.status != AudioBackendStatus.completed || t.elapsedMilliseconds < 1800) { await w(20); } }
    }
    print('T bad=$never of 60');
    await b.dispose(); await cdn.close(); await log.close();
  }, timeout: const Timeout(Duration(minutes: 2)));
}
