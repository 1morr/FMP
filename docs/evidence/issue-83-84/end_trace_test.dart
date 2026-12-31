// ignore_for_file: avoid_print
import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/media_kit_backend.dart';
import 'package:fmp/playback/backends/relay/stream_relay.dart';
import 'package:fmp/playback/backends/relayed_backend.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart' as mk;
import '../test/support/fake_cdn.dart';
import '../test/support/fragmented_mp4.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  test('trace', () async {
    mk.MediaKit.ensureInitialized();
    final file = FragmentedMp4(fragments: 2);
    final cdn = await FakeCdn.start(file.bytes);
    final n = mk.NativePlayer(
      configuration: const mk.PlayerConfiguration(logLevel: mk.MPVLogLevel.debug),
    );
    final t = Stopwatch()..start();
    var on = false;
    void say(String s) {
      if (on) print('T ${(t.elapsedMicroseconds / 1000).toStringAsFixed(1)} $s');
    }
    final b = RelayedBackend(
      relay: StreamRelay(hls: false, onEvent: (e) => say('relay $e')),
      replacePlayers: false,
      createPlayer: () => MediaKitBackend(native: n),
    );
    n.stream.completed.listen((v) => say('mk completed=$v'));
    n.stream.playing.listen((v) => say('mk playing=$v'));
    n.stream.buffering.listen((v) => say('mk buffering=$v'));
    n.stream.position.listen((v) => say('mk position=${v.inMicroseconds / 1e6}'));
    n.stream.log.listen((l) {
      if (l.prefix.startsWith('ao') || l.prefix == 'cplayer') say('mpv [${l.prefix}] ${l.text.trim()}');
    });
    b.states.listen((s) => say('backend ${s.status.name} playing=${s.playing} ${s.position.inMicroseconds / 1e6}/${s.duration?.inMicroseconds}'));
    var stop = false;
    var last = '';
    unawaited(() async {
      while (!stop) {
        final v = [for (final p in ['time-pos', 'eof-reached', 'pause', 'core-idle', 'audio-pts']) await n.getProperty(p)].join(' ');
        if (v != last) say('poll pos/eof/pause/idle/apts $v');
        last = v;
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
    }());
    Future<void> w(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    Future<void> ended() async {
      final limit = Stopwatch()..start();
      while (b.state.status != AudioBackendStatus.completed && limit.elapsed.inSeconds < 20) { await w(1); }
      say('SEEN completed at ${b.state.position.inMicroseconds / 1e6}');
    }
    for (var i = 0; i < 4; i++) {
      final s = AudioStream(url: cdn.url('a$i'), segmentBase: file.segmentBase);
      on = false;
      await b.load(s);
      await b.play();
      await w(8800);
      on = true;
      print('T === $i natural end');
      await ended();
      await w(2000);
      for (final again in ['first', 'second']) {
        print('T === $i to the end, $again');
        say('seek');
        await b.seek(b.state.duration!);
        say('seek returned; backend ${b.state.status.name} ${b.state.position}');
        await w(2500);
        say('SETTLED ${b.state.status.name} ${b.state.position}');
      }
    }
    stop = true;
    await w(100);
    await b.dispose();
    await cdn.close();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
