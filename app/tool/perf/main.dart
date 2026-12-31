// 性能檢查的 App 端：真的畫面與真的播放器，音源的回應是假的，封面與無聲的音訊由
// `tool/perf.dart` 在本機給。只由它建置與啟動，不是產品的一部分。
//
// 量的時候視窗浮在最上面、幾乎透明，不搶前景（決定 0144 的量法），所以自己告訴
// Flutter「在前景」，裝飾性動畫才會照平常的樣子跑。
import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Service, Timeline;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/audio_backend_lifecycle.dart';
import 'package:fmp/app/router.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/app/storage_notice.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/platform/audio_session.dart';
import 'package:fmp/platform/cover_image.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/platform/log_directory.dart';
import 'package:fmp/platform/media_controls.dart';
import 'package:fmp/playback/media_controls.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart' show Spinner;
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/player/player_background.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:go_router/go_router.dart';

import '../../test/support/scratch_data.dart';
import '../src/perf.dart';
import 'mac_process.dart';

final _env = Platform.environment;
final _host = 'http://127.0.0.1:${_env['PERF_PORT']}';
final _http = HttpClient();

/// 告訴 `tool/perf.dart` 一件事，等它做完才往下；回來的是它的回答，多半是空的。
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
  final _binding = FmpBinding.ensureInitialized();
  final _frames = <ui.FrameTiming>[];
  late final _window = MacWindow.main();
  late final ProviderContainer _container;

  final _only = {
    for (final name in (_env['PERF_ONLY'] ?? '').split(','))
      if (name.isNotEmpty) name,
  };
  bool _wants(String name) => _only.isEmpty || _only.contains(name);

  final int _windows = int.parse(_env['PERF_WINDOWS'] ?? '5');
  final int _songs = int.parse(_env['PERF_SONGS'] ?? '300');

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

  GoRouter get _router =>
      GoRouter.of(_find((w) => w is Navigator && w.key != null)!);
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
      'service': '${(await Service.getInfo()).serverWebSocketUri}',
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

    if (_wants('away')) await _away();
    if (_wants('home')) await _repeat('home_playing');
    if (_wants('player') || _wants('paused')) {
      unawaited(_router.push(playerPath));
      await _wait(1200);
      if (_wants('player')) await _repeat('player_playing');
      await _container.read(playbackProvider.notifier).pause();
      await _wait(600);
      if (_wants('paused')) await _repeat('player_paused');
      _router.pop();
      await _wait(1000);
      if (_wants('paused')) await _repeat('home_paused');
      await _container.read(playbackProvider.notifier).resume();
      await _wait(500);
    }
    if (_wants('long')) await _longTrack();
    if (_wants('home_scroll')) {
      final home = _find((w) => w is HomePage)!;
      // 分開量：GPU 是整組算一個數字，一組三次就只有一個（決定 0157）。
      for (var i = 0; i < PerfLimits.fullScreenScrollTimes; i++) {
        await _measure('home_scroll', () => _scroll(4000, home));
      }
    }
    if (_wants('window_resize')) await _windowResize();
    if (_wants('scroll')) {
      await _queueScroll();
      await _playlistScroll();
    }
    if (_wants('memory')) await _changeSongs();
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
          pluginHostProvider.overrideWith(
            (ref) async => PluginHost(
              bundles: await _bundles(),
              log: log,
              httpAdapter: _FakeBilibili(),
              // ignore: invalid_use_of_visible_for_testing_member -- 量性能用的 App，音訊在本機的假 CDN
              allowLoopbackMedia: true,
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
    if (!_only.contains('home_scroll')) return bundles;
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

  /// 切到別的 App 時：這個 App 是在背景開的，還沒有自己說「在前景」以前，系統給
  /// 的就是不在前面的狀態。播放頁暫停著，只剩裝飾性動畫會動，應該一格都不畫。
  Future<void> _away() async {
    unawaited(_router.push(playerPath));
    await _wait(1200);
    await _container.read(playbackProvider.notifier).pause();
    await _wait(800);
    final state = _binding.lifecycleState;
    await _measure('away', () => _wait(1500), inFront: false);
    if (state == AppLifecycleState.resumed) {
      throw StateError('the app was opened in front, nothing to measure');
    }
    await _measure('back', () => _wait(1500));
    _router.pop();
    await _container.read(playbackProvider.notifier).resume();
    await _wait(1000);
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
  Future<void> _measure(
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
      _alsoMoving = null;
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
        'alsoMoving': ?_alsoMoving,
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
      final timed = [
        for (final f in frames)
          if (f.timestampInMicroseconds(ui.FramePhase.buildStart) case final at
              when at >= from && at < to)
            f,
      ];
      final own = [
        for (final f in timed)
          math.max(
            f.buildDuration.inMicroseconds,
            f.rasterDuration.inMicroseconds,
          ),
      ];
      await _tell('sample', {
        ...sample,
        'drawn': drawn,
        'seconds': (to - from) / 1e6,
        'frames': own.length,
        'fps': own.length * 1e6 / (to - from),
        'slow': own.where((micros) => micros > 16700).length,
        'over8': own.where((micros) => micros > 8000).length,
        'build': _p95(timed, (f) => f.buildDuration),
        'raster': _p95(timed, (f) => f.rasterDuration),
        'worst': own.fold(0, math.max) / 1000,
      });
    }
  }

  /// 95% 的格不超過幾毫秒。
  static double _p95(
    List<ui.FrameTiming> frames,
    Duration Function(ui.FrameTiming frame) of,
  ) {
    if (frames.isEmpty) return 0;
    final all = [for (final f in frames) of(f).inMicroseconds]..sort();
    return all[(all.length * .95).floor()] / 1000;
  }

  /// 同一件事量 [_windows] 次，每次 1.5 秒。
  Future<void> _repeat(String name) =>
      _measure(name, () => _wait(1500), times: _windows);

  /// 3 小時的長片。前提是畫面上只剩進度條在動，所以在音樂庫量：首頁的「最近播放」
  /// 一定有正在播的這首，那一列的等化器一秒動 12 次。前提不成立時（[_decor]）
  /// `judgePerf` 判 `VOID`。
  Future<void> _longTrack() async {
    final long = _track(9000, length: const Duration(hours: 3));
    unawaited(_queue.playTemporarily(long));
    if (!await _sounding(long.ref.trackId, 8000)) {
      throw StateError('the long track never played: $_playing');
    }
    _router.go(Destination.library.path);
    await _wait(1500);
    await _measure('long_track', () async {
      final before = _decor();
      await _wait(5000);
      _alsoMoving = {...before, ..._decor()}.toList();
    });
    _router.go(Destination.home.path);
    await _queue.next();
    await _wait(500);
  }

  /// 進度條以外，畫面上正在動的裝飾：等化器、轉圈、播放頁的背景。
  Set<String> _decor() {
    final found = <String>{};
    void visit(Element element) {
      final widget = element.widget;
      if (widget is Equalizer && widget.playing ||
          widget is LoadingRing ||
          widget is Spinner ||
          widget is PlayerBackground) {
        found.add('${widget.runtimeType}');
      }
      element.visitChildren(visit);
    }

    _binding.rootElement!.visitChildren(visit);
    return found;
  }

  /// 這一次量的時候 [_decor] 看到的；沒看是 null。
  List<String>? _alsoMoving;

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

  /// 像拖視窗的角那樣，1440×810 與 2560×1400 之間來回一趟，每 8 毫秒換一次大小。首頁與
  /// 播放頁各量三次。
  Future<void> _windowResize() async {
    Future<void> drag() async {
      const ms = 3000;
      final watch = Stopwatch()..start();
      while (watch.elapsedMilliseconds < ms) {
        final t = 1 - (watch.elapsedMilliseconds / ms * 2 - 1).abs();
        _resize(
          (1440 + 1120 * t).roundToDouble(),
          (810 + 590 * t).roundToDouble(),
        );
        await _wait(8);
      }
    }

    _resize(1440, 810);
    await _wait(1500);
    await drag();
    await _measure('home_resize', drag, times: 3);
    unawaited(_router.push(playerPath));
    await _wait(1200);
    await _measure('player_resize', drag, times: 3);
    _router.pop();
    _resize(_size.$1, _size.$2);
    await _wait(1000);
  }

  /// 佇列面板要 1200 寬才常駐；量完換回原來的大小。
  Future<void> _queueScroll() async {
    if (_size.$1 < 1200) _resize(1200, 700);
    await _wait(1500);
    final list = _find((w) => w is UpNext);
    if (list == null) throw StateError('the queue panel is not on screen');
    // 先捲一趟：第一次出現的封面要解碼，那是載入，不是捲動。
    await _scroll(1000, list);
    await _measure('queue_scroll', () => _scroll(4000, list));
    _resize(_size.$1, _size.$2);
    await _wait(800);
  }

  /// 自己的歌單 1,000 首（票 064）。
  Future<void> _playlistScroll() async {
    final playlists = _container.read(playlistsProvider.notifier);
    final mine = await playlists.create('1,000 首');
    await playlists.add(mine, [for (var i = 0; i < 1000; i++) _track(i)]);
    openLocalPlaylist(_find((w) => w is HomePage)!, mine);
    await _wait(1500);
    final list = _find((w) => w is PlaylistView);
    if (list == null) throw StateError('the playlist is not on screen');
    await _scroll(1000, list);
    await _measure('playlist_scroll', () => _scroll(4000, list));
    _router.pop();
    await _wait(1000);
  }

  /// 連換歌：每次都要換到佇列的下一首並出聲，才換再下一首；有一首沒有就停下。前
  /// [_warmUp] 首填滿圖片快取，不算。在換之前與換完各讀一次還留著的記憶體。
  Future<void> _changeSongs() async {
    await _queue.playAt(0);
    var at = 0;
    Future<int> change(int count, {bool leaking = false}) async {
      for (var i = 0; i < count; i++) {
        unawaited(_queue.next());
        if (!await _sounding(_id(++at), 3000)) return i;
        if (leaking) await _leak();
      }
      return count;
    }

    final drawn = await _drawing();
    final warm =
        await _sounding(_id(0), 3000) && await change(_warmUp) == _warmUp;
    final before = await _held();
    _binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final watch = Stopwatch()..start();
    final played = warm ? await change(_songs, leaking: true) : 0;
    final seconds = watch.elapsedMilliseconds / 1000;
    await _tell('memory', {
      'before': before,
      'after': await _held(),
      'drawn': drawn && await _drawing(),
      'songs': _songs,
      'played': played,
      'seconds': seconds,
    });
  }

  static const _warmUp = 50;

  /// 回收垃圾之後還留著的記憶體，MB。先跟 Flutter 說視窗看不見了，它就停畫：一直在
  /// 畫時視窗畫布的張數會變，一張 15 MB，停下來才固定剩一張（`MacWindow.canvases`）。
  /// 等不到就照實回報張數，由 `judgePerf` 算成不算。各讀十次取最低的：還沒收完的
  /// 東西只會讓數字變高，真的漏掉的每一次都在。
  Future<Map<String, num>> _held() async {
    await _wait(1000);
    final drawing = _window.canvases;
    _binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    for (var i = 0; i < 100 && _window.canvases != 1; i++) {
      await _wait(100);
    }
    final heap = jsonDecode(await _tell('collect')) as double;
    returnFreedPages();
    final reads = [
      for (var i = 0; i < 10; i++)
        await _wait(100).then(
          (_) => {
            'malloc': mallocMegabytes(),
            'graphics': graphicsMegabytes(),
            'physical': footprintMegabytes(pid),
          },
        ),
    ];
    return {
      'drawing': drawing, // 停畫之前有幾張，只留著查
      'canvases': _window.canvases,
      'heap': heap,
      for (final part in reads.first.keys)
        part: [for (final read in reads) read[part]!].reduce(math.min),
    };
  }

  final _leaked = <Object>[];

  /// `--leak`：每首故意留住 200 KB，證明這項檢查抓得到。
  Future<void> _leak() async {
    const bytes = 200000;
    switch (_env['PERF_LEAK']) {
      case 'dart':
        _leaked.add(Uint8List(bytes));
      case 'native':
        leakNative(bytes);
      case 'pages':
        leakPages(bytes);
      case 'image':
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(const Color(0xff123456), BlendMode.src);
        final picture = recorder.endRecording();
        // 224 見方、每個像素 4 位元組。
        _leaked.add(await picture.toImage(224, 224));
        picture.dispose();
    }
  }
}
