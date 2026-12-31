import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/media_kit_backend.dart';
import 'package:media_kit/media_kit.dart' as mk;

void main() {
  final env = Platform.environment;
  Duration ms(int v) => Duration(milliseconds: v);
  Future<void> w(int v) => Future<void>.delayed(ms(v));
  test('all', () async {
    mk.MediaKit.ensureInitialized(libmpv: env['MPV']);
    AudioStream song(String f, int i) =>
        AudioStream(url: Uri.parse('${env['DIR']}/$f'));
    final n = mk.NativePlayer(configuration: const mk.PlayerConfiguration());
    await n.setProperty('ao', 'null');
    final b = MediaKitBackend(native: n);
    bool done() => b.state.status == AudioBackendStatus.completed;
    Future<bool> ended([int max = 40]) async {
      for (var i = 0; i < max && !done(); i++) {
        await w(100);
      }
      await w(200);
      return done();
    }

    Future<String> now() async {
      final p = double.parse(await n.getProperty('time-pos'));
      await w(700);
      final q = double.parse(await n.getProperty('time-pos'));
      return '${b.state.status.name} playing=${b.state.playing} pos=${b.state.position.inMilliseconds} reallyMoving=${q > p + .3}';
    }

    var k = 0;
    Future<Duration> start() async {
      await b.load(song(k.isEven ? 'a.wav' : 'b.wav', k++));
      await b.play();
      await w(500);
      return b.state.duration!;
    }

    for (var i = 0; i < 6; i++) {
      var len = await start();
      await b.seek(len);
      print('RESULT A drag-to-end while playing: ended=${await ended(15)}');
      await b.seek(len);
      await w(500);
      print('RESULT A2 again to the end: ${await now()}');
      await b.seek(ms(2000));
      await w(300);
      print('RESULT A3 then to 2s: ${await now()}');
      len = await start();
      await b.seek(len - ms(400));
      await ended();
      await b.seek(len - ms(1500));
      await ended();
      await b.seek(len);
      await w(500);
      print('RESULT B ended, back, ended, to the end: ${await now()}');
      await b.seek(ms(2000));
      await w(300);
      print('RESULT B2 then to 2s: ${await now()}');
      await b.pause();
      await b.play();
      await w(300);
      print('RESULT B3 then pause, play: ${await now()}');
      len = await start();
      await b.seek(len - ms(400));
      await ended();
      await b.seek(len);
      await w(500);
      print('RESULT C ended by itself, to the end: ${await now()}');
    }
    await b.dispose();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
