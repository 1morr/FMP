import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../test/support/fragmented_mp4.dart';
import 'src/dart_heap.dart';
import 'src/device_lock.dart';
import 'src/perf.dart';
import 'src/shared_devices.dart';

/// 性能檢查（決定 0134、0144、0157），macOS 的 profile 版。在 `app/` 裡跑：
///
///     dart run tool/perf.dart [選項]
///
/// 建置量測用的 App、拿 Mac 上三種裝置的鎖（獨占）、開起來量約一分半，逐項印出 `ok`、`FAIL` 或
/// `VOID`。退出碼：0 全過；1 有一項不過；2 沒有不過，但有的這次不算（視窗沒有
/// 畫面，或數字太散）；64 用法不對。
///
/// 量的視窗浮在最上面、幾乎透明、不收滑鼠也不搶前景，量的時候電腦可以照常用；
/// 別的工作吃滿 CPU 時數字會散。封面與音訊由本機給，音訊是無聲的，不連音源。
///
/// - `--no-build`：用上次建好的。`--app <FMP Dev.app>`：量別處留著的一份，比改前
///   改後用。
/// - `--only away,home,player,paused,long,scroll,home_scroll,window_resize,memory`：
///   只量這幾項（`home_scroll` 只在全螢幕有門檻，平常不量；`window_resize` 是連續拖動
///   視窗大小，只列數字、不判，平常也不量）。
/// - `--fullscreen`：把視窗開到 2560×1440 @2x，只判 GPU；螢幕不夠大就說不算。首頁
///   捲動量三次取中位數，有一次不算就整項不算。
/// - `--theme light`：淺色主題；預設深色。
/// - `--windows <n>`：CPU 每項量幾次（預設 5）。`--songs <n>`：換幾首（預設 300）。
/// - `--leak dart|native|image|pages`：換歌時每首故意漏 200 KB，試記憶體那項真的會
///   不過。`pages` 直接向系統要頁，只有實體記憶體看得到。
/// - `--out <檔>`：每一段的原始數字接在這個檔後面，一行一筆 JSON。
/// - `--cover`：故意把視窗排到桌布底下整個蓋住，試「這次不算」。
Future<void> main(List<String> args) async {
  final app = File.fromUri(Platform.script).parent.parent;
  final options = _parse(args);
  if (options == null || !Platform.isMacOS) {
    stderr.writeln(
      'usage: dart run tool/perf.dart [options] (macOS only; '
      'the options are in the header of tool/perf.dart)',
    );
    exit(64);
  }
  final given = options.values['app'];
  final bundle = Directory(
    given ?? '${app.path}/build/macos/Build/Products/Profile/FMP Dev.app',
  );
  if (given == null && !options.flags.contains('no-build')) {
    final build = await Process.start(
      'flutter',
      [
        'build', 'macos', '--profile', //
        '-t', 'tool/perf/main.dart',
        '--dart-define=FMP_SCRATCH_DATA=fmp-perf',
      ],
      workingDirectory: app.path,
      mode: ProcessStartMode.inheritStdio,
    );
    if (await build.exitCode != 0) exit(1);
  }

  // 量的時候別的裝置也不能有人用，免得搶 CPU。
  final devices = SharedDevices.forRepo(app, SharedDevice.mac);
  await devices.acquireMissing(stderr);
  int code;
  try {
    final other = _openApps();
    if (other.isNotEmpty) {
      stderr.writeln(
        'Another FMP Dev is open; close it first, it was not measured:\n'
        '${other.join('\n')}',
      );
      code = 2;
    } else {
      code = await _measure(bundle, options);
    }
  } finally {
    await devices.release();
  }
  exit(code);
}

/// 開著的 FMP Dev。只看執行檔：命令列裡剛好寫到這個名字的 shell 不算。
List<String> _openApps() => [
  for (final line in LineSplitter.split(
    '${Process.runSync('ps', ['-Axo', 'pid=,comm=']).stdout}',
  ))
    if (line.endsWith('/MacOS/FMP Dev')) line.trim(),
];

typedef _Options = ({Set<String> flags, Map<String, String> values});

_Options? _parse(List<String> args) {
  final flags = <String>{};
  final values = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--no-build' || '--fullscreen' || '--cover':
        flags.add(args[i].substring(2));
      case '--app' ||
              '--only' ||
              '--theme' ||
              '--windows' ||
              '--songs' ||
              '--leak' ||
              '--out'
          when i + 1 < args.length:
        values[args[i].substring(2)] = args[++i];
      default:
        return null;
    }
  }
  if (!const {
    null,
    'dart',
    'native',
    'image',
    'pages',
  }.contains(values['leak'])) {
    return null;
  }
  return (flags: flags, values: values);
}

/// 整輪最多這麼久；卡住時關掉自己開的 App。
const _deadline = Duration(minutes: 6);

Future<int> _measure(Directory bundle, _Options options) async {
  final fullScreen = options.flags.contains('fullscreen');
  final audio = FragmentedMp4(fragments: 200);
  final covers = [for (var i = 0; i < 24; i++) _cover(i)];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final done = Completer<String?>();
  final samples = <PerfSample>[];
  PerfSample? hello;
  String? service;
  DartHeap? heap;
  PerfSample? memory;
  (int?, DateTime)? gpuBefore;
  double? gpu;
  final out = options.values['out'] == null
      ? null
      : File(options.values['out']!);

  Future<(int?, DateTime)> gpuNow() async {
    final ioreg = await Process.run('ioreg', [
      '-r', '-c', 'AGXDeviceUserClient', '-l', '-w0', //
    ]);
    return (
      gpuNanoseconds('${ioreg.stdout}', hello!['pid']! as int),
      DateTime.now(),
    );
  }

  /// 做 App 要的事；有回答的才不是 null。
  Future<Object?> event(PerfSample e) async {
    switch (e['kind']) {
      case 'hello':
        // 連 VM service 的網址帶著一次性的密碼，不寫進 `--out`。
        service = e.remove('service') as String?;
        hello = e;
      case 'begin':
        gpuBefore = await gpuNow();
      case 'end':
        final (used, at) = await gpuNow();
        final (before, since) = gpuBefore!;
        gpu = used == null || before == null
            ? null
            : (used - before) / 10 / at.difference(since).inMicroseconds;
      case 'sample':
        e['gpu'] = gpu;
        samples.add(e);
      case 'collect':
        final dart = heap ??= await DartHeap.open(service!);
        // 第一次放掉的 Dart 物件，手上的圖與 malloc 要等收尾跑完才放。
        await dart.collect();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await dart.collect();
        return dart.usedMegabytes();
      case 'memory':
        memory = e;
      case 'failed':
        done.complete(hideService('${e['error']}', service));
      case 'done':
        done.complete(null);
    }
    if (e['kind'] case 'hello' || 'sample' || 'memory') {
      e['load'] = _load();
      e['theme'] = options.values['theme'] ?? 'dark';
      out?.writeAsStringSync('${jsonEncode(e)}\n', mode: FileMode.append);
      if (e['kind'] == 'sample') stderr.writeln(_line(e));
    }
    return null;
  }

  server.listen((request) async {
    final path = request.uri.path;
    try {
      if (path == '/event') {
        final answer = await event(
          jsonDecode(await utf8.decodeStream(request)) as PerfSample,
        );
        if (answer != null) request.response.write(jsonEncode(answer));
        await request.response.close();
      } else if (path.startsWith('/cover/')) {
        final i = int.parse(path.split('/').last.split('.').first);
        await _serve(request, covers[i % covers.length], 'image/png');
      } else {
        await _serve(request, audio.bytes, 'video/mp4');
      }
    } on Object catch (error) {
      // 播放器讀到一半就斷線不是錯誤；App 等不到回應時由期限收掉。
      if (path != '/event') return;
      final shown = hideService('$error', service);
      stderr.writeln('$path: $shown');
      if (!done.isCompleted) done.complete(shown);
    }
  });

  stderr.writeln('Load before: ${_load()}');
  final launched = await Process.run('open', [
    '-g', '-n', //
    for (final MapEntry(:key, :value) in {
      'PERF_PORT': '${server.port}',
      'PERF_INIT': '${audio.segmentBase.initialization}',
      'PERF_INDEX': '${audio.segmentBase.index}',
      'PERF_SIZE': fullScreen ? '2560x1440' : '800x600',
      'PERF_ONLY':
          options.values['only'] ??
          (fullScreen
              ? 'player,home_scroll'
              : 'away,home,player,paused,long,scroll,memory'),
      'PERF_THEME': options.values['theme'] ?? 'dark',
      'PERF_WINDOWS': options.values['windows'] ?? '5',
      'PERF_SONGS': options.values['songs'] ?? '300',
      'PERF_LEAK': options.values['leak'] ?? '',
      'PERF_COVER': options.flags.contains('cover') ? '1' : '0',
    }.entries) ...['--env', '$key=$value'],
    bundle.path,
  ]);
  if (launched.exitCode != 0) {
    stderr.writeln('Could not open the app: ${launched.stderr}');
    await server.close(force: true);
    return 1;
  }
  final error = await done.future.timeout(
    _deadline,
    onTimeout: () => 'no answer within ${_deadline.inMinutes} minutes',
  );
  await heap?.close();
  await server.close(force: true);
  if (hello case final hello?) await _closeApp(hello['pid']! as int);
  stderr.writeln('Load after: ${_load()}');
  if (error != null) {
    stdout.writeln('FAIL the measurement did not finish: $error');
    return 1;
  }

  final (width, height, scale) = (
    hello!['width']! as num,
    hello!['height']! as num,
    hello!['scale']! as num,
  );
  stdout.writeln(
    '\nWindow ${width.round()}×${height.round()} @${scale}x, '
    '${(hello!['hz']! as num).round()} Hz',
  );
  final big = isFullScreen5K(width, height, scale);
  if (fullScreen && !big) {
    stdout.writeln(
      'VOID full screen: needs 2560×1440 @2x, this display cannot hold it',
    );
    return 2;
  }
  final results = judgePerf(samples: samples, memory: memory, fullScreen: big);
  results.forEach(stdout.writeln);
  return perfExitCode(results);
}

/// App 量完自己會結束；3 秒內沒有就關掉它，下一輪才不會說「已經開著」。
Future<void> _closeApp(int pid) async {
  for (var i = 0; i < 30; i++) {
    if (Process.runSync('ps', ['-p', '$pid']).exitCode != 0) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  Process.killPid(pid);
}

String _line(PerfSample s) {
  String n(String key) => (s[key] as num?)?.toStringAsFixed(1) ?? '?';
  return '  ${'${s['name']}'.padRight(15)} cpu ${n('cpu')}%  gpu ${n('gpu')}%  '
      '${n('fps')} fps  slow ${s['slow']}  over 8 ms ${s['over8']} of '
      '${s['frames']}  worst ${n('worst')} ms  '
      'p95 build ${n('build')} raster ${n('raster')}  '
      'load ${s['load']}${s['drawn'] == true ? '' : '  (not drawn)'}'
      '${sampleProblem(s) == null ? '' : '  (${sampleProblem(s)})'}';
}

/// 一分鐘的系統負載。
String _load() =>
    '${Process.runSync('sysctl', ['-n', 'vm.loadavg']).stdout}'.split(' ')[1];

Future<void> _serve(HttpRequest request, Uint8List body, String type) async {
  final response = request.response;
  final range = RegExp(r'^bytes=(\d*)-(\d*)$')
      .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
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
