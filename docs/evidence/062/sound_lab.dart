// 票 062 的音量試驗入口（macOS）：真的資料庫、真的播放器，音源的回應是假的，音訊是
// 本機的 -60 dB 正弦波（幾乎聽不到）。視窗幾乎透明、不搶前景。用
// http://127.0.0.1:47993/<指令> 操作，怎麼跑見 README.md。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/audio_backend_lifecycle.dart';
import 'package:fmp/app/i18n/language.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/platform/log_directory.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/playback/volume.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/selection_action_bar.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/now_playing/volume_button.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/test/support/scratch_data.dart';
import '../076/menu_lab.dart' as lab;

const _port = 47993;
const _seconds = 40;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // KEEP=1 接著上一次的資料開，就是重開 App。
  await useScratchData(
    fresh: Platform.environment['KEEP'] != '1',
    howToRun: 'see docs/evidence/062/README.md',
  );
  final data = await appDataDirectory();
  final log = await Log.open(logDirectory(data), minimumLevel: LogLevel.info);
  final storage = await openStorage(await databaseFile(data), log);
  final tone = _tone();
  final covers = [for (var i = 0; i < 8; i++) await _cover(i)];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
  runApp(
    buildRoot(
      overrides: [
        logProvider.overrideWithValue(log),
        appDatabaseProvider.overrideWithValue(storage.database),
        savedQueueProvider.overrideWithValue(storage.saved),
        savedSettingsProvider.overrideWithValue(storage.settings),
        pluginHostProvider.overrideWith(
          (ref) async => PluginHost(
            bundles: await loadBundledPlugins(rootBundle),
            log: log,
            httpAdapter: _FakeSource(),
            allowLoopbackMedia: true,
          ),
        ),
        // 插件把封面網址改成 https 並加上尺寸，本機的伺服器接不了：直接照號碼給。
        coverImageLoaderProvider.overrideWithValue((url) {
          final i = RegExp(r'cover/(\d+)').firstMatch(url)![1]!;
          return MemoryImage(covers[int.parse(i) % 8]);
        }),
        audioBackendOverride(() => createAudioBackend(log)),
      ],
    ),
  );
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  lab.window.floatUnseen();
  WidgetsBinding.instance.handleAppLifecycleStateChanged(
    AppLifecycleState.resumed,
  );
  late final container = ProviderScope.containerOf(lab.navigator);
  await for (final request in server) {
    final path = request.uri.path;
    if (path.startsWith('/audio/')) {
      unawaited(_serve(request, path.contains('badx') ? null : tone));
      continue;
    }
    // 不等它：加歌、換歌要載入音訊，音訊也是這個伺服器給的。
    unawaited(() async {
      try {
        // 視窗在背景，改大小時系統會再說一次「不在前景」，焦點就停了。
        final before = WidgetsBinding.instance.lifecycleState;
        if (before != AppLifecycleState.resumed) {
          _lifecycle.add('${before?.name}');
          WidgetsBinding.instance.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        final reply = await _command(request.uri, container, server);
        request.response.write('$reply\n');
      } on Object catch (e, s) {
        request.response.write('ERROR $e\n$s');
      }
      await request.response.close();
    }());
  }
}

Future<Object> _command(Uri uri, ProviderContainer c, HttpServer server) async {
  final q = uri.queryParameters;
  final queue = c.read(queueProvider.notifier);
  final playback = c.read(playbackProvider.notifier);
  final volume = c.read(volumeProvider.notifier);
  switch (uri.path) {
    case '/info':
      return pid;
    case '/play':
      await queue.add([
        for (final id in ['a', 'b', 'badx', 'c', 'd']) _track(id),
      ]);
      await playback.resume();
    case '/resume':
      await playback.resume();
    case '/next':
      await queue.next();
    case '/end':
      // 跳到快播完：播放器自己接到預載的那首。
      await playback.seek(const Duration(seconds: _seconds - 2));
    case '/level':
      await volume.setLevel(double.parse(q['v']!));
    case '/mute':
      await volume.toggleMute();
    case '/state':
      final s = c.read(playbackProvider);
      return '${s?.track.title} ${s?.status.name} ${s?.position.inSeconds}s '
          '${c.read(volumeProvider)}';
    case '/add':
      await queue.add([for (final id in q['ids']!.split(',')) _track(id)]);
    case '/count':
      final entries = c.read(queueProvider).entries;
      return '${entries.length} ${entries.skip(entries.length - 2).map((e) => e.track.title).join(',')}';
    case '/many':
      await queue.add([for (var i = 0; i < 1200; i++) _track('m$i')]);
    default:
      return await _drive(uri.path, q, c);
  }
  return 'ok';
}

HardwareKeyboard get _keyboard => HardwareKeyboard.instance;

/// 送一個按鍵事件，走和真的鍵盤一樣的路（全域的處理，再來是焦點）。
void _key(LogicalKeyboardKey key, {required bool down}) {
  final physical = PhysicalKeyboardKey(key.keyId);
  final at = Duration(milliseconds: DateTime.now().millisecondsSinceEpoch);
  final event = down
      ? KeyDownEvent(physicalKey: physical, logicalKey: key, timeStamp: at)
      : KeyUpEvent(physicalKey: physical, logicalKey: key, timeStamp: at);
  if (_keyboard.handleKeyEvent(event)) return;
  // ignore: deprecated_member_use -- 測試綁定以外送按鍵只有這條路。
  ServicesBinding.instance.keyEventManager.keyMessageHandler?.call(
    // ignore: deprecated_member_use
    KeyMessage([event], null),
  );
}

const _keys = {
  'tab': LogicalKeyboardKey.tab,
  'up': LogicalKeyboardKey.arrowUp,
  'down': LogicalKeyboardKey.arrowDown,
  'enter': LogicalKeyboardKey.enter,
  'delete': LogicalKeyboardKey.delete,
  'escape': LogicalKeyboardKey.escape,
  'alt': LogicalKeyboardKey.altLeft,
  'meta': LogicalKeyboardKey.metaLeft,
};

/// [key] 是元件的 `Key('…')`；沒給就用 `x`、`y`。
Offset _at(Map<String, String> q) {
  if (q['key'] case final key?) {
    final box =
        lab.all((e) => e.widget.key == Key(key)).last.renderObject!
            as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero));
  }
  if (q['text'] case final text?) {
    final found = lab.texts().where((t) => t.text == text);
    return (q['last'] == '1' ? found.last : found.first).rect.center;
  }
  return Offset(double.parse(q['x']!), double.parse(q['y']!));
}

Rect _bar() {
  final box =
      lab.all((e) => e.widget is VolumeEdge).last.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// 滑鼠在播放列上來回 [seconds] 秒，記下每一格。
Future<String> _sweep(double seconds) => _whileWatching(() async {
  final bar = _bar();
  final watch = Stopwatch()..start();
  for (var i = 0; watch.elapsedMilliseconds < seconds * 1000; i++) {
    lab.hover(
      bar.center +
          Offset(
            math.sin(i / 90) * bar.width * .47,
            math.sin(i / 31) * bar.height * .4,
          ),
    );
    await lab.wait(8);
  }
});

/// [act] 期間 Flutter 畫的每一格，播放列切成 16×2 格後各格的平均亮度，一格一行，
/// 開頭是毫秒。
Future<String> _whileWatching(Future<void> Function() act) async {
  final bar = _bar();
  final view = RendererBinding.instance.renderViews.first;
  final ratio = view.flutterView.devicePixelRatio;
  final size = view.flutterView.physicalSize;
  final watch = Stopwatch()..start();
  final lines = <String>[];
  var reading = Future<void>.value();
  var on = true;
  WidgetsBinding.instance.addPersistentFrameCallback((_) {
    if (!on) return;
    final at = watch.elapsedMilliseconds;
    // ignore: invalid_use_of_protected_member
    final scene = view.layer!.buildScene(ui.SceneBuilder());
    final image = scene.toImageSync(size.width.round(), size.height.round());
    scene.dispose();
    reading = reading.then((_) async {
      final bytes = (await image.toByteData())!;
      image.dispose();
      final row = size.width.round() * 4;
      final cells = [
        for (var r = 0; r < 2; r++)
          for (var c = 0; c < 16; c++)
            _luma(
              bytes,
              row,
              Rect.fromLTWH(
                (bar.left + bar.width * c / 16) * ratio,
                (bar.top + bar.height * r / 2) * ratio,
                bar.width / 16 * ratio,
                bar.height / 2 * ratio,
              ),
            ).toStringAsFixed(1),
      ];
      lines.add('$at ${cells.join(' ')}');
    });
  });
  await act();
  on = false;
  await reading;
  return lines.join('\n');
}

double _luma(ByteData bytes, int row, Rect cell) {
  var (sum, n) = (0.0, 0);
  for (var y = cell.top.round(); y < cell.bottom.round(); y += 4) {
    for (var x = cell.left.round(); x < cell.right.round(); x += 4) {
      final at = y * row + x * 4;
      sum +=
          .21 * bytes.getUint8(at) +
          .72 * bytes.getUint8(at + 1) +
          .07 * bytes.getUint8(at + 2);
      n++;
    }
  }
  return sum / n;
}

int _pointer = 900;
final _lifecycle = <String>[];

Future<Object> _drive(
  String path,
  Map<String, String> q,
  ProviderContainer c,
) async {
  switch (path) {
    case '/shot':
      return base64Encode(await lab.shot());
    case '/texts':
      return lab.texts().map((t) => t.text).join('|');
    case '/size':
      lab.window.resize(0, double.parse(q['w']!), double.parse(q['h']!));
      await lab.wait(400);
    case '/theme':
      await c
          .read(themeModeProvider.notifier)
          .set(ThemeMode.values.byName(q['m']!));
      await lab.wait(400);
    case '/rows':
      // 佇列裡選取的列；有焦點外框的加 *。
      return [
        for (final e in lab.all((e) => e.widget is TrackRow))
          if ((e.widget as TrackRow).placeInQueue &&
              (e.widget as TrackRow).selected)
            '${(e.widget as TrackRow).track.title}'
                '${(e.widget as TrackRow).focused ? '*' : ''}',
      ].join(',');
    case '/picked':
      // 首頁選取的列。
      return [
        for (final e in lab.all((e) => e.widget is TrackRow))
          if (!(e.widget as TrackRow).placeInQueue &&
              (e.widget as TrackRow).selected)
            (e.widget as TrackRow).track.title,
      ].join(',');
    case '/lang':
      await c
          .read(languageProvider.notifier)
          .set(AppLocaleUtils.parse(q['v']!));
      await lab.wait(300);
    case '/frames':
      // 動作列與音量浮層的框；沒有的不列。
      return [
        for (final (name, test) in [
          ('bar', (Widget w) => w is SelectionActionBar),
          ('slider', (Widget w) => w is VolumeSlider),
        ])
          for (final e in lab.all((e) => test(e.widget)))
            if (e.renderObject case final RenderBox box when box.hasSize)
              '$name '
                  '${box.localToGlobal(Offset.zero).dx.toStringAsFixed(1)} '
                  '${box.localToGlobal(Offset.zero).dy.toStringAsFixed(1)} '
                  '${box.size.width.toStringAsFixed(1)} '
                  '${box.size.height.toStringAsFixed(1)}',
      ].join(';');
    case '/debug':
      return 'lifecycle $_lifecycle, focus '
          '${FocusManager.instance.primaryFocus?.debugLabel}, keys '
          '${_keyboard.logicalKeysPressed.map((k) => k.keyLabel)}';
    case '/slow':
      timeDilation = double.parse(q['v']!);
      return 'ok';
    case '/has':
      return lab.all((e) => e.widget.key == Key(q['key']!)).length;
    case '/open':
      return lab.all((e) => e.widget is VolumeSlider).length;
    case '/bar':
      final box =
          lab.all((e) => e.widget is VolumeEdge).last.renderObject!
              as RenderBox;
      final rect = MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      );
      return '${rect.left.toStringAsFixed(1)} ${rect.top.toStringAsFixed(1)} '
          '${rect.width.toStringAsFixed(1)}x${rect.height.toStringAsFixed(1)}';
    case '/ring':
      // 現在畫著焦點外框的是什麼。
      final rings = lab.all(
        (e) => e.widget is FocusRing && (e.widget as FocusRing).visible,
      );
      if (rings.length != 1) return '${rings.length} rings';
      var place = 'other';
      rings.single.visitAncestorElements((e) {
        if (e.widget is TrackRow) place = 'row';
        if (e.widget is UpNext && place == 'row') place = 'queue row';
        return true;
      });
      return place;
    case '/sweep':
      return _sweep(double.parse(q['s']!));
    case '/flip':
      return _whileWatching(() async {
        timeDilation = .001;
        final mode = c.read(themeModeProvider.notifier);
        await mode.set(ThemeMode.values.byName(q['m']!));
        await lab.wait(500);
        timeDilation = 1;
      });
    case '/key':
      final focus = FocusManager.instance.primaryFocus?.context;
      if (q['k'] == 'tab' &&
          focus?.findAncestorStateOfType<EditableTextState>() != null) {
        // 輸入欄裡的 Tab 在 macOS 由系統的輸入法交給 App，叫的是這個。
        Actions.invoke(focus!, const NextFocusIntent());
        break;
      }
      final names = q['k']!.split('+');
      for (final name in names) {
        _key(_keys[name]!, down: true);
      }
      for (final name in names.reversed) {
        _key(_keys[name]!, down: false);
      }
    case '/hold':
      _key(_keys[q['k']]!, down: q['down'] == '1');
    case '/hover':
      lab.hover(_at(q));
    case '/click':
      lab.click(_at(q), right: q['right'] == '1');
    case '/wheel':
      GestureBinding.instance.handlePointerEvent(
        PointerScrollEvent(
          viewId: WidgetsBinding.instance.platformDispatcher.views.first.viewId,
          device: 77,
          position: _at(q),
          scrollDelta: Offset(0, double.parse(q['dy']!)),
        ),
      );
    case '/down' || '/move' || '/up':
      final at = path == '/up' ? _last : _at(q);
      final view =
          WidgetsBinding.instance.platformDispatcher.views.first.viewId;
      GestureBinding.instance.handlePointerEvent(
        path == '/down'
            ? PointerDownEvent(
                viewId: view,
                pointer: ++_pointer,
                device: 77,
                kind: PointerDeviceKind.mouse,
                position: at,
              )
            : path == '/move'
            ? PointerMoveEvent(
                viewId: view,
                pointer: _pointer,
                device: 77,
                kind: PointerDeviceKind.mouse,
                position: at,
                delta: at - _last,
              )
            : PointerUpEvent(
                viewId: view,
                pointer: _pointer,
                device: 77,
                kind: PointerDeviceKind.mouse,
                position: at,
              ),
      );
      _last = at;
    default:
      return 'unknown';
  }
  await lab.settle();
  return 'ok';
}

Offset _last = Offset.zero;

/// 畫出來的封面，每張顏色不同。
Future<Uint8List> _cover(int i) async {
  final recorder = ui.PictureRecorder();
  Color color(double turn, double light) =>
      HSLColor.fromAHSL(1, (i * 47 + turn) % 360, .6, light).toColor();
  Canvas(recorder)
    ..drawColor(color(0, .45), BlendMode.src)
    ..drawCircle(const Offset(160, 170), 120, Paint()..color = color(60, .7))
    ..drawRect(
      const Rect.fromLTWH(0, 300, 400, 100),
      Paint()..color = color(200, .3),
    );
  final image = await recorder.endRecording().toImage(400, 400);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

const _titles = [
  '示範歌曲',
  '示範歌曲：很長的測試曲名 with English title，兩行也放不下的那一種長度',
  'Demo Song',
];

/// 插件只認 BV 開頭加 10 個字。
String _bvid(String id) => 'BV${id.padLeft(10, '1')}';

Track _track(String id) => Track(
  ref: TrackRef(pluginId: 'bilibili', trackId: _bvid(id)),
  title: id,
  author: '示範作者',
  duration: const Duration(seconds: _seconds),
  coverUrl: 'http://127.0.0.1:$_port/cover/${id.hashCode % 8}',
);

class _FakeSource implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelled,
  ) async {
    final path = options.uri.path;
    final Object? data = path.contains('ranking')
        ? {
            'list': [
              for (var i = 0; i < 100; i++)
                {
                  'bvid': _bvid('r$i'),
                  'title': '${_titles[i % _titles.length]} ${i + 1}',
                  'owner': {'name': '示範作者'},
                  'duration': _seconds,
                  'videos': 1,
                  'pic': 'http://127.0.0.1:$_port/cover/${i % 8}',
                  'stat': {'view': 1000},
                },
            ],
          }
        : path.contains('pagelist')
        ? [
            {'cid': 1, 'page': 1, 'part': 'p', 'duration': _seconds},
          ]
        : path.contains('playurl')
        ? {
            'dash': {
              'audio': [
                {
                  'baseUrl':
                      'http://127.0.0.1:$_port/audio/'
                      '${options.uri.queryParameters['bvid']}.wav'
                      '?deadline=4102444800',
                  'bandwidth': 134695,
                  'codecs': 'mp4a.40.2',
                },
              ],
            },
          }
        : null;
    return ResponseBody.fromString(
      jsonEncode({
        'code': data == null ? -404 : 0,
        'message': '',
        'data': data,
      }),
      200,
      headers: {
        'content-type': ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// 440 Hz、振幅 0.001（-60 dB）的單聲道 WAV。
Uint8List _tone() {
  const rate = 48000;
  final samples = Int16List(rate * _seconds);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = (32.767 * math.sin(2 * math.pi * 440 * i / rate)).round();
  }
  final header = ByteData(44);
  void text(int at, String s) {
    for (var i = 0; i < 4; i++) {
      header.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  text(8, 'WAVE');
  text(12, 'fmt ');
  text(36, 'data');
  header
    ..setUint32(4, 36 + samples.lengthInBytes, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, samples.lengthInBytes, Endian.little);
  return Uint8List.fromList([
    ...header.buffer.asUint8List(),
    ...samples.buffer.asUint8List(),
  ]);
}

/// [body] 是 null 時回一段不是音訊的東西：播放器會報壞掉、換新的。
Future<void> _serve(HttpRequest request, Uint8List? body) async {
  final bytes = body ?? Uint8List.fromList(List.filled(200000, 7));
  final response = request.response;
  final range = RegExp(r'^bytes=(\d+)-(\d*)$')
      .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
  final start = range == null ? 0 : int.parse(range[1]!);
  final end = math.min(
    int.tryParse(range?[2] ?? '') ?? bytes.length - 1,
    bytes.length - 1,
  );
  if (range != null) {
    response
      ..statusCode = HttpStatus.partialContent
      ..headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${bytes.length}',
      );
  }
  response
    ..headers.contentType = ContentType('audio', 'wav')
    ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
    ..contentLength = end - start + 1
    ..add(Uint8List.sublistView(bytes, start, end + 1));
  try {
    await response.close();
  } on Object {
    // 播放器讀到一半就斷線不是錯誤。
  }
}
