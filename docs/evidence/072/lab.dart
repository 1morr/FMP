// 票 072 的主控端：照排好的順序開各版本的試驗 App，每一段記下 GPU 用量、時脈、耗電、
// 系統負載與別的程式用掉的 GPU，一行一筆 JSON。在 `app/` 裡跑，見 README.md：
//
//     dart run --packages=.dart_tool/package_config.json ../docs/evidence/072/lab.dart \
//       --out <檔> [--rounds 5] [--first 0] [--shots <目錄>] <名字>=<段落,段落…> …
//
// 每一輪把所有 App 各開一次，順序逐輪輪替；一個 App 裡的段落每輪重新洗牌（固定種子）。
// 名字是 build/072/apps/ 底下的 <名字>.app；`名字#2=` 是同一個 App 再開一次。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../app/test/support/fragmented_mp4.dart';
import '../../../app/tool/src/device_lock.dart';
import '../../../app/tool/src/shared_devices.dart';

final _repo = File.fromUri(Platform.script).parent.parent.parent.parent;
final _work = '${_repo.path}/build/072';

/// 別的程式用掉的 GPU 超過這麼多、或一分鐘負載超過這麼多，那一段作廢（量之前定的）。
const maxOthers = 5.0;
const maxLoad = 12.0;

/// 開 App 前與每一段開始前，最多等這麼久讓機器靜下來。
const beforeOpen = Duration(minutes: 8);
const beforeSegment = Duration(seconds: 100);

Future<void> main(List<String> args) async {
  var (rounds, first) = (5, 0);
  String? out, shots;
  final apps = <(String, List<String>)>[];
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--rounds':
        rounds = int.parse(args[++i]);
      case '--first':
        first = int.parse(args[++i]);
      case '--out':
        out = args[++i];
      case '--shots':
        shots = args[++i];
      case final a:
        final at = a.indexOf('=');
        apps.add((a.substring(0, at), a.substring(at + 1).split(',')));
    }
  }
  final lock = SharedDevices.forRepo(
    Directory('${_repo.path}/app'),
    SharedDevice.mac,
  );
  await lock.acquire(stderr);
  final monitor = await Process.start('$_work/gpumon', const []);
  final lines = StreamIterator(
    monitor.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  try {
    for (var round = first; round < first + rounds; round++) {
      final order = [
        ...apps.skip(round % apps.length),
        ...apps.take(round % apps.length),
      ];
      for (final (name, plan) in order) {
        final open = Process.runSync('ps', ['-Axo', 'comm=']).stdout as String;
        if (LineSplitter.split(open).any((l) => l.endsWith('/MacOS/FMP Dev'))) {
          throw StateError('another FMP Dev is open');
        }
        await _quiet(beforeOpen, times: 4);
        await _run(
          name,
          [...plan]..shuffle(math.Random(round * 31 + 7)),
          round: round,
          out: File(out!),
          shots: shots,
          monitor: monitor,
          lines: lines,
        );
      }
    }
  } finally {
    monitor.kill();
    await lock.release();
  }
  exit(0);
}

/// 連續 [times] 次（各隔一秒）都安靜才算；[own] 是自己開的 App，不算別人。
Future<void> _quiet(Duration limit, {int? own, int times = 1}) async {
  final watch = Stopwatch()..start();
  var good = 0;
  while (true) {
    final a = await _clients();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final b = await _clients();
    final (others, top, _) = _others(a, b, own);
    final load = _load();
    good = others <= maxOthers && load <= maxLoad ? good + 1 : 0;
    if (good >= times) return;
    if (watch.elapsed > limit) {
      stderr.writeln('still busy: load $load, others $others% $top');
      return;
    }
  }
}

typedef _Clients = ({DateTime at, Map<String, int> used});

/// 每個用 GPU 的行程（`pid 名字`）到現在累計的 GPU 奈秒。
Future<_Clients> _clients() async {
  final text =
      '${(await Process.run('ioreg', ['-r', '-c', 'AGXDeviceUserClient', '-l', '-w0'])).stdout}';
  final used = <String, int>{};
  for (final client in text.split('+-o ')) {
    final who = RegExp(
      r'"IOUserClientCreator" = "pid (\d+), ([^"]*)"',
    ).firstMatch(client);
    if (who == null) continue;
    for (final line in client.split('\n')) {
      if (!line.contains('"AppUsage"')) continue;
      for (final m in RegExp(r'"accumulatedGPUTime"=(\d+)').allMatches(line)) {
        used.update(
          '${who[1]} ${who[2]}',
          (v) => v + int.parse(m[1]!),
          ifAbsent: () => int.parse(m[1]!),
        );
      }
    }
  }
  return (at: DateTime.now(), used: used);
}

double _percent(int ns, _Clients a, _Clients b) =>
    ns / 10 / b.at.difference(a.at).inMicroseconds;

/// 自己與 WindowServer 以外的合計，與最多的三個（只留程式名）。
(double, Map<String, double>, double) _others(
  _Clients a,
  _Clients b,
  int? own,
) {
  final each = <String, double>{};
  var server = 0.0;
  for (final MapEntry(key: who, value: ns) in b.used.entries) {
    final percent = _percent(ns - (a.used[who] ?? ns), a, b);
    if (who.startsWith('$own ')) continue;
    if (who.endsWith('WindowServer')) {
      server += percent;
      continue;
    }
    each.update(
      who.substring(who.indexOf(' ') + 1),
      (v) => v + percent,
      ifAbsent: () => percent,
    );
  }
  final top =
      (each.entries.toList()..sort((x, y) => y.value.compareTo(x.value))).take(
        3,
      );
  return (
    each.values.fold(0.0, (x, y) => x + y),
    {
      for (final e in top)
        if (e.value >= .1) e.key: double.parse(e.value.toStringAsFixed(1)),
    },
    server,
  );
}

double _load() => double.parse(
  '${Process.runSync('sysctl', ['-n', 'vm.loadavg']).stdout}'.split(' ')[1],
);

/// 這一段為什麼不算；沒問題是 null。
String? _problem(Map<String, Object?> e, Map<String, Object?> extra) {
  if (e['drawn'] != true) return 'not drawn';
  if ((extra['others']! as double) > maxOthers) return 'gpu busy';
  if ((extra['load_after']! as double) > maxLoad) return 'load';
  final wanted = '${e['name']}'.contains('pause') ? 'paused' : 'playing';
  final states = e['states']! as List;
  if (states.length != 1 || states.single != wanted) return 'was $states';
  if (e['tracks'] != 1) return 'another track';
  if (e['wheel'] case final num wheel
      when (e['scrolled']! as num) < wheel / 2) {
    return 'did not scroll';
  }
  return null;
}

Future<void> _run(
  String name,
  List<String> plan, {
  required int round,
  required File out,
  required String? shots,
  required Process monitor,
  required StreamIterator<String> lines,
}) async {
  final audio = FragmentedMp4(fragments: 200);
  final covers = [for (var i = 0; i < 24; i++) _cover(i)];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final done = Completer<String?>();
  Map<String, Object?>? hello;
  late _Clients before;
  late Map<String, Object?> clocks;
  late double load;
  var extra = <String, Object?>{};

  Future<Map<String, Object?>> clock() async {
    monitor.stdin.writeln();
    await lines.moveNext();
    return jsonDecode(lines.current) as Map<String, Object?>;
  }

  Future<String> event(Map<String, Object?> e) async {
    switch (e['kind']) {
      case 'hello':
        hello = e;
      case 'begin':
        await _quiet(beforeSegment, own: hello!['pid']! as int);
        load = _load();
        clocks = await clock();
        before = await _clients();
      case 'end':
        final after = await _clients();
        final now = await clock();
        final pid = hello!['pid']! as int;
        int own(_Clients c) => c.used.entries
            .where((x) => x.key.startsWith('$pid '))
            .fold(0, (sum, x) => sum + x.value);
        final (others, _, windowServer) = _others(before, after, pid);
        extra = {
          'gpu': _percent(own(after) - own(before), before, after),
          'gpu_seconds': after.at.difference(before.at).inMicroseconds / 1e6,
          'others': others,
          'window_server': windowServer,
          'load': load,
          'load_after': _load(),
          'clocks': {
            for (final k in now.keys) k: (now[k]! as int) - (clocks[k]! as int),
          },
        };
      case 'sample':
        final problem = _problem(e, extra);
        out.writeAsStringSync(
          '${jsonEncode({'app': name.split('#').first, 'round': round, 'void': ?problem, ...e, ...extra, 'at': DateTime.now().toIso8601String().substring(11, 19), 'hz': hello!['hz'], 'window': '${hello!['width']}x${hello!['height']}@${hello!['scale']}'})}\n',
          mode: FileMode.append,
        );
        String n(Object? v) => (v! as num).toStringAsFixed(1).padLeft(5);
        stderr.writeln(
          '$round ${name.padRight(8)} ${'${e['name']}'.padRight(18)} '
          'gpu ${n(extra['gpu'])}%  ${n(e['fps'])} fps  cpu ${n(e['cpu'])}%  '
          'others ${n(extra['others'])}%  load ${n(load)}  ${problem ?? ''}',
        );
        if (problem != null) return 'retry';
      case 'failed':
        done.complete('${e['error']}');
      case 'done':
        done.complete(null);
    }
    return 'ok';
  }

  server.listen((request) async {
    final path = request.uri.path;
    try {
      if (path == '/event') {
        request.response.write(
          await event(
            jsonDecode(await utf8.decodeStream(request))
                as Map<String, Object?>,
          ),
        );
        await request.response.close();
      } else if (path.startsWith('/shot/')) {
        final file = File('$shots/$name-${request.uri.pathSegments.last}')
          ..parent.createSync(recursive: true);
        await file.openWrite().addStream(request);
        await request.response.close();
      } else if (path.startsWith('/cover/')) {
        await _serve(
          request,
          covers[int.parse(path.split('/').last.split('.').first) % 24],
          'image/png',
        );
      } else {
        await _serve(request, audio.bytes, 'video/mp4');
      }
    } on Object catch (error) {
      if (path == '/event' || path.startsWith('/shot'))
        stderr.writeln('$path: $error');
    }
  });
  final app = '$_work/apps/${name.split('#').first}.app';
  if (!Directory(app).existsSync()) throw StateError('not built: $app');
  await Process.run('open', [
    '-g', '-n', //
    for (final MapEntry(:key, :value) in {
      'PERF_PORT': '${server.port}',
      'PERF_INIT': '${audio.segmentBase.initialization}',
      'PERF_INDEX': '${audio.segmentBase.index}',
      'PERF_SIZE': '2560x1440',
      'PERF_THEME': 'dark',
      'LAB_PLAN': plan.join(','),
      if (shots != null) 'LAB_SHOTS': '1',
    }.entries) ...['--env', '$key=$value'],
    app,
  ]);
  Timer(const Duration(seconds: 20), () {
    if (hello == null && !done.isCompleted)
      done.complete('the app never answered');
  });
  final error = await done.future.timeout(
    const Duration(minutes: 9),
    onTimeout: () => 'timed out',
  );
  await server.close(force: true);
  if (hello?['pid'] case final int pid) {
    for (
      var i = 0;
      i < 30 && Process.runSync('ps', ['-p', '$pid']).exitCode == 0;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (Process.runSync('ps', ['-p', '$pid']).exitCode == 0)
      Process.killPid(pid);
  }
  // 少一份不要緊，下一份照量；輪數不夠再補。
  if (error != null) stderr.writeln('SKIPPED $name: $error');
}

Future<void> _serve(HttpRequest request, Uint8List body, String type) async {
  final response = request.response;
  final range = RegExp(
    r'^bytes=(\d*)-(\d*)$',
  ).firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
  var start = 0;
  var end = body.length - 1;
  if (range != null) {
    final from = int.tryParse(range[1]!);
    final to = int.tryParse(range[2]!);
    if (from != null) {
      start = from;
      if (to != null) end = math.min(to, end);
    } else if (to != null) {
      start = math.max(0, body.length - to);
    }
    if (start > end) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      return response.close();
    }
    response
      ..statusCode = HttpStatus.partialContent
      ..headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${body.length}',
      );
  }
  response
    ..headers.contentType = ContentType.parse(type)
    ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
    ..headers.set(HttpHeaders.cacheControlHeader, 'max-age=86400')
    ..contentLength = end - start + 1
    ..add(Uint8List.sublistView(body, start, end + 1));
  await response.close();
}

/// 720 見方的假封面：漸層加雜點，像照片那樣壓不小。每張顏色不同。
Uint8List _cover(int seed) {
  const size = 720;
  final random = math.Random(seed);
  final base = [for (var i = 0; i < 6; i++) random.nextInt(200)];
  final raw = Uint8List(size * (size * 3 + 1));
  var at = 0;
  for (var y = 0; y < size; y++) {
    raw[at++] = 0; // 這一列不做 filter
    for (var x = 0; x < size; x++) {
      for (var c = 0; c < 3; c++) {
        final mix = (base[c] * (size - y) + base[c + 3] * x) ~/ size;
        raw[at++] = math.min(255, mix ~/ 2 + 40 + random.nextInt(12));
      }
    }
  }
  final header = ByteData(13)
    ..setUint32(0, size)
    ..setUint32(4, size)
    ..setUint8(8, 8) // 每色 8 位元
    ..setUint8(9, 2); // RGB
  final png = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    png
      ..add((ByteData(4)..setUint32(0, data.length)).buffer.asUint8List())
      ..add(body)
      ..add((ByteData(4)..setUint32(0, _crc(body))).buffer.asUint8List());
  }

  chunk('IHDR', header.buffer.asUint8List());
  chunk('IDAT', zlib.encode(raw));
  chunk('IEND', const []);
  return png.takeBytes();
}

int _crc(List<int> bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return crc ^ 0xffffffff;
}
