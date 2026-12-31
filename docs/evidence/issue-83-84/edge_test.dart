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
    final n = mk.NativePlayer(configuration: const mk.PlayerConfiguration());
    await n.setProperty('ao', 'null');
    final b = MediaKitBackend(native: n);
    AudioStream song(String f) =>
        AudioStream(url: Uri.parse('${env['DIR']}/$f'));
    Future<void> show(String l, [int wait = 1000]) async {
      await w(wait);
      final p = await n.getProperty('time-pos');
      await w(400);
      final q = await n.getProperty('time-pos');
      print(
        'RESULT $l: ${b.state.status.name} playing=${b.state.playing} pos=${b.state.position.inMilliseconds}/${b.state.duration?.inMilliseconds} mpv=$p->$q eof=${await n.getProperty('eof-reached')}',
      );
    }

    for (final f in [
      's100.wav',
      's200.wav',
      's251.wav',
      's300.wav',
      'over.wav',
    ]) {
      for (var i = 0; i < 3; i++) {
        await b.load(song(f));
        await b.play();
        final len = b.state.duration!;
        await b.seek(len);
        await show('$f end');
        await b.seek(len);
        await show('$f end again');
        await b.seek(len);
        await show('$f end third');
        await b.seek(Duration.zero);
        await show('$f start', 100);
        await w(4500);
        await show('$f after');
      }
    }
    for (var i = 0; i < 3; i++) {
      final a = song('a.wav');
      await b.load(a);
      await b.seek(b.state.duration!);
      await show('paused at end');
      await b.play();
      await show('then play');
      await b.pause();
      await b.seek(b.state.duration!);
      await show('ended, paused, end');
      await b.play();
      await show('then play');
    }
    // 接到預載的那條，長度還沒補上就拖到最尾。
    for (var i = 0; i < 3; i++) {
      await b.load(song('s300.wav'));
      final a = song('a.wav');
      await b.preload(a);
      await b.play();
      while (!identical(b.state.stream, a)) {
        await w(1);
      }
      print('RESULT advanced duration=${b.state.duration}');
      await b.seek(ms(6000));
      await show('advanced, end');
      await b.seek(ms(6000));
      await show('advanced, end again');
      await b.seek(ms(1000));
      await show('advanced, 1s', 300);
    }
    await b.dispose();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
