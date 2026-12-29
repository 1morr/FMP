// 票 072 的試驗入口：`app/tool/perf/main.dart` 加上「一次開 App、照 LAB_PLAN 逐段
// 量」。負載（八張榜、滾輪）與每段的量法不變。由 lab.dart 建置與啟動，見 README.md。
//
// LAB_PLAN 是逗號分開的段落，每段是 `+` 接起來的開關，例如
// `base,bar=off,charts=1+cover=0`。
import 'dart:ffi' as ffi;
import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/audio_backend_lifecycle.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/app/storage_notice.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/lab_flags.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/platform/audio_session.dart';
import 'package:fmp/platform/cover_image.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/platform/log_directory.dart';
import 'package:fmp/platform/media_controls.dart';
import 'package:fmp/playback/media_controls.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/home/home_page.dart';

import '../../test/support/scratch_data.dart';
import 'mac_process.dart';

final _env = Platform.environment;
final _host = 'http://127.0.0.1:${_env['PERF_PORT']}';
final _http = HttpClient();

/// 告訴 `tool/perf.dart` 一件事，等它記完才往下。
Future<String> _tell(
  String kind, [
  Map<String, Object?> data = const {},
]) async {
  final request = await _http.postUrl(Uri.parse('$_host/event'));
  request.write(jsonEncode({'kind': kind, ...data}));
  return utf8.decodeStream(await request.close());
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

String _id(int i) => 'BV1${i.toString().padLeft(9, 'x')}';
String _cover(int i) => '$_host/cover/${i % 24}.png';

const _songLength = Duration(seconds: 200);

Track _track(int i, {Duration length = _songLength}) => Track(
  ref: TrackRef(pluginId: 'bilibili', trackId: _id(i)),
  title: '佇列第 $i 首 很長的測試曲名 with English title $i',
  author: '作者 $i',
  duration: length,
  coverUrl: _cover(i),
  coverLargeUrl: _cover(i),
);

/// B 站的假回應：排行榜 100 首、每首一 P、音訊是本機的無聲檔。
class _FakeBilibili implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelled,
  ) async {
    final path = options.uri.path;
    final Object? data;
    if (path.contains('ranking')) {
      data = {
        'list': [
          for (var i = 0; i < 100; i++)
            {
              'bvid': _id(i),
              'title': '排行榜第 $i 首 測試曲名 Song Title $i',
              'owner': {'name': '作者 $i'},
              'duration': _songLength.inSeconds,
              'videos': 1,
              'pic': _cover(i),
              'stat': {'view': 123456 * (100 - i)},
            },
        ],
      };
    } else if (path.contains('pagelist')) {
      data = [
        {'cid': 1, 'page': 1, 'part': 'p', 'duration': _songLength.inSeconds},
      ];
    } else if (path.contains('playurl')) {
      data = {
        'dash': {
          'audio': [
            {
              'baseUrl':
                  '$_host/audio/${options.uri.queryParameters['bvid']}.m4s'
                  '?deadline=4102444800',
              'bandwidth': 134695,
              'codecs': 'mp4a.40.2',
              'SegmentBase': {
                'Initialization': _env['PERF_INIT'],
                'indexRange': _env['PERF_INDEX'],
              },
            },
          ],
        },
      };
    } else {
      data = null;
    }
    return ResponseBody.fromString(
      jsonEncode({
        'code': data == null ? -404 : 0,
        'message': '0',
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

Future<void> main() async {
  Timer(const Duration(minutes: 10), () => exit(3));
  var (kind, data) = ('done', <String, Object?>{});
  try {
    await _Run().start();
  } on Object catch (error, stack) {
    (kind, data) = ('failed', {'error': '$error\n$stack'});
  }
  try {
    await _tell(kind, data).timeout(const Duration(seconds: 2));
  } on Object {
    // 那一端收到就關了伺服器，不一定等得到回應。
  }
  exit(0);
}

class _Run {
  final _binding = WidgetsFlutterBinding.ensureInitialized();
  final _frames = <ui.FrameTiming>[];
  late final _window = MacWindow.main();
  late final ProviderContainer _container;

  /// `800x600` 這種；沒給就是平常的視窗大小。
  late final (double, double) _size = () {
    final [w, h] = (_env['PERF_SIZE'] ?? '800x600').split('x');
    return (double.parse(w), double.parse(h));
  }();

  /// 比主螢幕寬時往左伸出去：往右可能露在第二個螢幕上，就不是整個被蓋住了。
  void _resize(double width, double height) {
    final display = _binding.platformDispatcher.views.first.display;
    final room = display.size.width / display.devicePixelRatio;
    _window.resize(math.min(0, room - width), width, height);
  }

  Element? _find(bool Function(Widget widget) test, {Element? within}) {
    Element? found;
    void visit(Element element) {
      if (found != null) return;
      if (test(element.widget)) {
        found = element;
      } else {
        element.visitChildren(visit);
      }
    }

    (within ?? _binding.rootElement!).visitChildren(visit);
    return found;
  }

  QueueController get _queue => _container.read(queueProvider.notifier);
  PlaybackState? get _playing => _container.read(playbackProvider);

  Future<void> start() async {
    _binding.addTimingsCallback(_frames.addAll);
    await _openApp();
    _resize(_size.$1, _size.$2);
    _window.floatUnseen();
    await _wait(500);
    final view = _binding.platformDispatcher.views.first;
    final size = view.physicalSize / view.devicePixelRatio;
    await _tell('hello', {
      'pid': pid,
      'width': size.width,
      'height': size.height,
      'scale': view.devicePixelRatio,
      'hz': view.display.refreshRate,
    });
    if (_env['PERF_COVER'] == '1') _window.sinkBelowDesktop();
    await _wait(1500);

    await _queue.add([for (var i = 0; i < 1200; i++) _track(i)]);
    if (!await _sounding(_id(0), 8000)) {
      throw StateError('the first track never played: $_playing');
    }
    await _wait(1000);

    final home = _find((w) => w is HomePage)!;
    await _scroll(2500, home); // 封面先解碼完
    for (final segment in _env['LAB_PLAN']!.split(',')) {
      await _apply(segment);
      await _wait(700);
      if (_art) {
        await _scroll(2500, home);
        await _wait(500);
      }
      if (_env['LAB_SHOTS'] == '1') await _shot(segment);
      // 主控端說這一段受干擾（回 retry）就當場重量；它在 begin 那裡等到安靜才回。
      for (var tries = 0; tries < 4; tries++) {
        final again = await _measure(
          segment,
          () => switch (_drive) {
            'none' => _wait(4000),
            'wheel' => _scroll(4000, home),
            final hz => _glide(4000, home, int.parse(hz)),
          },
        );
        if (!again) break;
      }
    }
  }

  /// wheel 是 perf.dart 的滾輪；數字是一秒捲幾次；none 不捲。
  String _drive = 'wheel';
  bool _paused = false;

  Future<void> _apply(String segment) async {
    Lab.reset();
    _art = false;
    _drive = 'wheel';
    var (pause, wide) = (false, true);
    for (final part in segment.split('+')) {
      final [key, ...rest] = part.split('=');
      final value = rest.firstOrNull ?? '';
      switch (key) {
        case 'base':
          break;
        case 'bar':
          Lab.bar = value;
        case 'side':
          Lab.side = value == '1';
        case 'charts':
          Lab.charts = int.parse(value);
        case 'covers':
          Lab.covers = value == '1';
        case 'moving':
          Lab.equalizer = Lab.progress = value == '1';
        case 'art':
          _art = value == '1';
        case 'panel':
          Lab.panel = value == '1';
        case 'drive':
          _drive = value;
        case 'pause':
          pause = true;
        case 'wide':
          wide = value == '1';
        default:
          throw StateError('unknown switch: $part');
      }
    }
    if (segment.contains('wide=') || _wideTouched) {
      _wideTouched = true;
      setWideGamut(wide);
    }
    if (pause != _paused) {
      final player = _container.read(playbackProvider.notifier);
      await (pause ? player.pause() : player.resume());
      _paused = pause;
    }
    void dirty(Element element) {
      element
        ..markNeedsBuild()
        ..visitChildren(dirty);
    }

    dirty(_find((w) => w is FmpApp)!);
  }

  bool _wideTouched = false;

  /// 插件把封面網址一律改成 https，本機的伺服器只有 http，所以 perf.dart 的榜上沒有
  /// 封面。真的時換回 http，封面才出得來。
  bool _art = false;

  Future<void> _shot(String name) async {
    final view = _binding.renderViews.first;
    // profile 版的 debugLayer 是 null。
    // ignore: invalid_use_of_protected_member
    final image = await (view.layer! as OffsetLayer).toImage(
      Offset.zero & view.size * view.flutterView.devicePixelRatio,
      pixelRatio: .25,
    );
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final request = await _http.postUrl(Uri.parse('$_host/shot/$name.png'));
    request.add(png!.buffer.asUint8List());
    await (await request.close()).drain<void>();
  }

  /// 和滾輪一樣快（一秒約 3,100 邏輯像素），一秒捲 [hz] 次，到頭就回頭。160 是每個
  /// vsync 一次；其他用計時器，沒捲的 vsync 就不排格。
  Future<void> _glide(int ms, Element list, int hz) async {
    final scrollable = _find((w) => w is Scrollable, within: list)!;
    final position =
        ((scrollable as StatefulElement).state as ScrollableState).position;
    final watch = Stopwatch()..start();
    var (down, moved, last) = (true, 0.0, 0);
    void step() {
      final now = watch.elapsedMicroseconds;
      final by = (now - last) / 1e6 * 3100;
      last = now;
      if (down && position.extentAfter == 0) down = false;
      if (!down && position.extentBefore == 0) down = true;
      position.jumpTo(
        (position.pixels + (down ? by : -by)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      moved += by;
    }

    if (hz >= 160) {
      final done = Completer<void>();
      void frame(Duration _) {
        if (watch.elapsedMilliseconds >= ms) return done.complete();
        step();
        _binding.scheduleFrameCallback(frame);
      }

      _binding.scheduleFrameCallback(frame);
      await done.future;
    } else {
      final timer = Timer.periodic(
        Duration(microseconds: 1000000 ~/ hz),
        (_) => step(),
      );
      await _wait(ms);
      timer.cancel();
    }
    _scrolled = (moved, moved);
  }

  Future<void> _openApp() async {
    await useScratchData(howToRun: 'run it with dart run tool/perf.dart');
    final data = await appDataDirectory();
    keepCoverCacheIn(data);
    final log = await Log.open(logDirectory(data), minimumLevel: LogLevel.info);
    await configureAudioSession(log);
    final storage = await openStorage(await databaseFile(data), log);
    final media = await createMediaControls(
      log,
      notificationChannelName: 'perf',
    );
    runApp(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          appDatabaseProvider.overrideWithValue(storage.database),
          savedQueueProvider.overrideWithValue(null),
          savedSettingsProvider.overrideWithValue({
            'appearance.theme': _env['PERF_THEME'] ?? 'dark',
          }),
          storageNoticeProvider.overrideWithValue(null),
          mediaControlsProvider.overrideWithValue(media),
          coverImageLoaderProvider.overrideWithValue(
            (url) => coverImage(
              _art ? url.replaceFirst('https://127', 'http://127') : url,
            ),
          ),
          pluginHostProvider.overrideWith(
            (ref) async => PluginHost(
              bundles: await _bundles(),
              log: log,
              httpAdapter: _FakeBilibili(),
            ),
          ),
          audioBackendOverride(() => createAudioBackend(log)),
        ],
      ),
    );
    await _binding.waitUntilFirstFrameRasterized;
    _container = ProviderScope.containerOf(_find((w) => w is FmpApp)!);
  }

  /// 量首頁捲動時多放幾個一樣的音源：一張排行榜在 5K 全螢幕填不滿一頁，沒得捲。
  Future<List<PluginBundle>> _bundles() async {
    final bundles = await loadBundledPlugins(rootBundle);
    final manifest = jsonDecode(bundles.first.manifest) as Map<String, Object?>;
    return [
      ...bundles,
      for (var i = 2; i <= 8; i++)
        PluginBundle(
          manifest: jsonEncode({...manifest, 'id': '${manifest['id']}$i'}),
          code: bundles.first.code,
        ),
    ];
  }

  /// 等 [id] 出聲；[ms] 內沒有就是 false。
  Future<bool> _sounding(String id, int ms) async {
    final watch = Stopwatch()..start();
    while (watch.elapsedMilliseconds < ms) {
      final now = _playing;
      if (now?.track.ref.trackId == id &&
          now!.status == PlaybackStatus.playing) {
        return true;
      }
      await _wait(4);
    }
    return false;
  }

  /// 系統還要這個視窗的畫面：看得到，而且排一格就真的畫出來。[inFront] 是假時
  /// 不說自己在前景。
  Future<bool> _drawing({bool inFront = true}) async {
    if (inFront) {
      _binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    if (!_window.visible) return false;
    _frames.clear();
    _binding.scheduleForcedFrame();
    for (var i = 0; i < 40; i++) {
      await _wait(25);
      if (_frames.isNotEmpty) return true;
    }
    return false;
  }

  /// 做 [times] 次 [body]，每次一筆：CPU、畫了幾格、有幾格太慢。GPU 由另一端在
  /// 頭尾各讀一次，算整組的。播放的狀態與位置也記下來，由 `sampleProblem` 看對不對。
  Future<bool> _measure(
    String name,
    Future<void> Function() body, {
    int times = 1,
    bool inFront = true,
  }) async {
    final samples = <Map<String, Object?>>[];
    final before = await _drawing(inFront: inFront);
    await _tell('begin', {'name': name});
    for (var i = 0; i < times; i++) {
      final start = _playing;
      final states = <String>[];
      final tracks = <TrackRef>{};
      final heard = _container.listen(playbackProvider, (_, now) {
        final state = now?.status.name ?? 'none';
        if (states.lastOrNull != state) states.add(state);
        if (now != null) tracks.add(now.track.ref);
      }, fireImmediately: true);
      _scrolled = null;
      final from = Timeline.now;
      final cpu = cpuNanoseconds();
      await body();
      final used = cpuNanoseconds() - cpu;
      final to = Timeline.now;
      heard.close();
      final end = _playing;
      samples.add({
        'name': name,
        'states': states,
        'tracks': tracks.length,
        'moved':
            ((end?.position ?? Duration.zero) -
                    (start?.position ?? Duration.zero))
                .inMilliseconds,
        if (_scrolled case (final wheel, final scrolled)) ...{
          'wheel': wheel,
          'scrolled': scrolled,
        },
        'cpu': used / 10 / (to - from),
        'from': from,
        'to': to,
      });
    }
    await _tell('end', {'name': name});
    await _wait(150); // FrameTiming 每 100 毫秒送一批
    final frames = [..._frames];
    final resumed = _binding.lifecycleState == AppLifecycleState.resumed;
    final drawn =
        before && resumed == inFront && await _drawing(inFront: inFront);
    for (final sample in samples) {
      final from = sample.remove('from')! as int;
      final to = sample.remove('to')! as int;
      final own = [
        for (final f in frames)
          if (f.timestampInMicroseconds(ui.FramePhase.buildStart) case final at
              when at >= from && at < to)
            math.max(
              f.buildDuration.inMicroseconds,
              f.rasterDuration.inMicroseconds,
            ),
      ];
      final answer = await _tell('sample', {
        ...sample,
        'drawn': drawn,
        'seconds': (to - from) / 1e6,
        'frames': own.length,
        'fps': own.length * 1e6 / (to - from),
        'slow': own.where((micros) => micros > 16700).length,
        'worst': own.fold(0, math.max) / 1000,
      });
      if (answer == 'retry') return true;
    }
    return false;
  }

  /// 上一次 [_scroll] 用滾輪要捲多遠，與清單真的走了多遠（邏輯像素）。
  (double, double)? _scrolled;

  /// 滑鼠滾輪在 [list] 中間捲它的清單 [ms] 毫秒，每兩秒或捲到頭時換方向。
  Future<void> _scroll(int ms, Element list) async {
    final viewId = _binding.platformDispatcher.views.first.viewId;
    final box = list.renderObject! as RenderBox;
    final at = box.localToGlobal(box.size.center(Offset.zero));
    final scrollable = _find((w) => w is Scrollable, within: list)!;
    final position =
        ((scrollable as StatefulElement).state as ScrollableState).position;
    var (wheel, moved) = (0.0, 0.0);
    var last = position.pixels;
    void track() {
      moved += (position.pixels - last).abs();
      last = position.pixels;
    }

    position.addListener(track);
    final watch = Stopwatch()..start();
    var (down, turned) = (true, 0);
    while (watch.elapsedMilliseconds < ms) {
      final now = watch.elapsedMilliseconds;
      final atEnd = (down ? position.extentAfter : position.extentBefore) == 0;
      if (atEnd || now - turned >= 2000) (down, turned) = (!down, now);
      _binding.handlePointerEvent(
        PointerScrollEvent(
          viewId: viewId,
          position: at,
          scrollDelta: Offset(0, down ? 28 : -28),
        ),
      );
      wheel += 28;
      await _wait(8);
    }
    position.removeListener(track);
    _scrolled = (wheel, moved);
  }
}

// 關掉廣色域：引擎沒有公開的開關，直接叫 FlutterView 的 setEnableWideGamut:。
void setWideGamut(bool on) {
  final process = ffi.DynamicLibrary.process();
  final send = process.lookup<ffi.Void>('objc_msgSend');
  final malloc = process
      .lookupFunction<
        ffi.Pointer<ffi.Uint8> Function(ffi.Size),
        ffi.Pointer<ffi.Uint8> Function(int)
      >('malloc');
  ffi.Pointer<ffi.Uint8> text(String s) {
    final p = malloc(s.length + 1);
    for (var i = 0; i < s.length; i++) {
      p[i] = s.codeUnitAt(i);
    }
    p[s.length] = 0;
    return p;
  }

  final named = process
      .lookupFunction<
        ffi.Pointer<ffi.Void> Function(ffi.Pointer<ffi.Uint8>),
        ffi.Pointer<ffi.Void> Function(ffi.Pointer<ffi.Uint8>)
      >('sel_registerName');
  final type = process
      .lookupFunction<
        ffi.Pointer<ffi.Void> Function(ffi.Pointer<ffi.Uint8>),
        ffi.Pointer<ffi.Void> Function(ffi.Pointer<ffi.Uint8>)
      >('objc_getClass');
  final get = send
      .cast<
        ffi.NativeFunction<
          ffi.Pointer<ffi.Void> Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Void>,
          )
        >
      >()
      .asFunction<
        ffi.Pointer<ffi.Void> Function(
          ffi.Pointer<ffi.Void>,
          ffi.Pointer<ffi.Void>,
        )
      >();
  var at = type(text('NSApplication'));
  for (final name in [
    'sharedApplication', 'windows', 'firstObject', //
    'contentViewController', 'flutterView',
  ]) {
    at = get(at, named(text(name)));
    if (at.address == 0) throw StateError('no $name');
  }
  send
      .cast<
        ffi.NativeFunction<
          ffi.Void Function(
            ffi.Pointer<ffi.Void>,
            ffi.Pointer<ffi.Void>,
            ffi.Bool,
          )
        >
      >()
      .asFunction<
        void Function(ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Void>, bool)
      >()(at, named(text('setEnableWideGamut:')), on);
}
