// 票 079：在 macOS 用現有的插件引擎、本機轉送與 just_audio 播 YouTube。只有這支 App，
// 不碰 FMP Dev 的資料；結果印到 stdout，網址不印。跑法見 ../README.md。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fjs/fjs.dart';
import 'package:flutter/widgets.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/just_audio_backend.dart';
import 'package:fmp/playback/backends/relay/stream_relay.dart';
import 'package:fmp/playback/backends/relayed_backend.dart';
import 'package:fmp/plugins/src/js_engine.dart';

final _clock = Stopwatch()..start();
void say(String line) =>
    stdout.writeln('[${(_clock.elapsedMilliseconds / 1000).toStringAsFixed(1).padLeft(6)}s] $line');

final _http = HttpClient();

Future<JsResult> _bridge(JsValue value) async {
  final req = value.value as Map;
  final url = Uri.parse(req['url'] as String);
  final request = await _http.openUrl(req['method'] as String, url);
  (req['headers'] as Map).forEach((k, v) => request.headers.set('$k', '$v'));
  final body = utf8.encode(req['body'] as String);
  if (body.isNotEmpty) request.contentLength = body.length;
  request.add(body);
  final response = await request.close();
  final text = await utf8.decodeStream(response);
  say('  ${req['method']} ${url.path} ${response.statusCode} ${text.length}B');
  return JsResult.ok(JsValue.from({'status': response.statusCode, 'body': text}));
}

Future<AudioStream> resolve(JsEngine engine, String id, String client) async {
  final value = await engine.call(
    module: invokeModule,
    method: 'invoke',
    params: [const JsValue.string('resolveStream'), JsValue.from({'trackId': id, 'only': client})],
  );
  final result = value.value as Map;
  if (result['error'] != null) throw StateError('${result['error']}');
  final ok = result['ok'] as Map;
  final base = ok['segmentBase'] as Map;
  return AudioStream(
    url: Uri.parse(ok['url'] as String),
    codec: ok['codec'] as String,
    bitrate: (ok['bitrate'] as num).toInt(),
    expiresAt: DateTime.fromMillisecondsSinceEpoch((ok['expiresAtMs'] as num).toInt(), isUtc: true),
    segmentBase: SegmentBase(
      initialization: ByteRange.parse(base['initialization'] as String),
      index: ByteRange.parse(base['indexRange'] as String),
    ),
  );
}

/// 等到 [test]，最多 [seconds] 秒；失敗直接丟。
Future<void> until(AudioBackend b, String what, int seconds, bool Function(AudioBackendState) test) async {
  final watch = Stopwatch()..start();
  while (!test(b.state)) {
    if (b.state.status == AudioBackendStatus.failed) throw StateError('$what: failed ${b.state.error}');
    if (watch.elapsed.inSeconds >= seconds) throw StateError('$what: timed out at ${b.state}');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  say('  $what after ${watch.elapsedMilliseconds}ms, position ${b.state.position}');
}

Future<void> play(AudioBackend b, AudioStream s, String label, {required bool toMiddle}) async {
  say('$label: load');
  await b.load(s);
  final length = b.state.duration!;
  say('  loaded, duration $length');
  await b.play();
  await until(b, 'sound from the start', 20, (x) => x.position > const Duration(milliseconds: 300));
  final middle = length ~/ 2;
  if (toMiddle) {
    // 每 20 秒記一次；中途停住超過 2 秒會被看出來。
    final started = Stopwatch()..start();
    final from = b.state.position;
    var next = 20;
    while (b.state.position < middle) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (b.state.status == AudioBackendStatus.failed) throw StateError('${b.state.error}');
      if (started.elapsed.inSeconds >= next) {
        say('  playing ${b.state.position} ${b.state.status.name}');
        next += 20;
      }
      if (started.elapsed > middle + const Duration(seconds: 20)) throw StateError('stalled at ${b.state}');
    }
    final stalled = started.elapsed - (b.state.position - from);
    say('  reached the middle ${b.state.position} without a seek, stalled ${stalled.inMilliseconds}ms');
  } else {
    await b.seek(middle);
    await until(b, 'sound after seeking to the middle $middle', 20, (x) => x.position > middle + const Duration(seconds: 3));
  }
  final tail = length - const Duration(seconds: 6);
  await b.seek(tail);
  await until(b, 'sound after seeking to the end $tail', 20, (x) => x.position > tail + const Duration(seconds: 2));
  await until(b, 'completed', 20, (x) => x.status == AudioBackendStatus.completed);
}

/// 經同一種轉送存下 init 與頭、中、尾各一段，之後用 ffmpeg 看是不是靜音。
Future<void> save(AudioStream s, String name) async {
  final relay = StreamRelay(hls: true);
  final served = await relay.open(s);
  Future<List<int>> get(String file) async {
    final r = await (await _http.getUrl(served.url.resolve(file))).close();
    return [await for (final c in r) ...c];
  }
  final list = utf8.decode(await get('index.m3u8'));
  final n = RegExp(r'^\d+\.m4s$', multiLine: true).allMatches(list).length;
  final init = await get('init.mp4');
  for (final (part, i) in [('start', 1), ('middle', n ~/ 2), ('end', n - 2)]) {
    final file = File('${Directory.systemTemp.path}/fmp-079-$name-$part.mp4');
    await file.writeAsBytes([...init, ...await get('$i.m4s')]);
    say('SAVED ${file.path}');
  }
  served.release();
  await relay.close();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ColoredBox(color: Color(0xFF202020)));
  say('pid $pid');
  Timer(const Duration(seconds: 200), () => exit(3));
  try {
    final watch = Stopwatch()..start();
    final engine = await createPluginEngine(code: utf8.decode(base64.decode(const String.fromEnvironment('PLUGIN'))), bridge: _bridge);
    say('engine ready in ${watch.elapsedMilliseconds}ms');
    for (final (label, id, client, toMiddle) in [
      if (!const bool.fromEnvironment('SKIP_RECENT'))
        ('recent, IOS_PRODUCER', '0wCBO6iRuTA', 'IOS_PRODUCER', true),
      ('two hours, IOS_PRODUCER', 'q0ff3e-A7DY', 'IOS_PRODUCER', false),
      ('normal, IOS_PRODUCER', 'dQw4w9WgXcQ', 'IOS_PRODUCER', false),
    ]) {
      // 每首用新的後端：沿用剛播完的那個，下一首一載入就被當成播完（recent-start-to-end.txt 結尾）。
      final backend = RelayedBackend(
        relay: StreamRelay(hls: true, onEvent: (m) => say('  relay: $m')),
        createPlayer: JustAudioBackend.new,
      );
      final stream = await resolve(engine, id, client);
      await play(backend, stream, label, toMiddle: toMiddle);
      await backend.dispose();
      await save(stream, id);
    }
    say('ALL DONE');
    await stdout.flush();
    exit(0);
  } catch (e) {
    say('FAILED ${e is HttpException || e is SocketException ? e.runtimeType : e}');
    await stdout.flush();
    exit(1);
  }
}
