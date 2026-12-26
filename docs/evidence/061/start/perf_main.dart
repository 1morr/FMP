// 量測用的入口：真的 App 畫面與真的播放器，API 用假回應，封面與音訊由外面的本機伺服器給。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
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
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/platform/audio_session.dart';
import 'package:fmp/platform/cover_image.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/platform/log_directory.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/platform/media_controls.dart';
import 'package:fmp/playback/media_controls.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:go_router/go_router.dart';


String _id(int i) => 'BV1${i.toString().padLeft(9, 'x')}';
final _port = int.parse(Platform.environment['PERF_PORT']!);
void out(String kind, Map<String, Object?> data) => stdout.writeln('PERF ${jsonEncode({'k': kind, 't': DateTime.now().microsecondsSinceEpoch, ...data})}');

class _Api implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? b, Future<void>? c) async {
    Object? data;
    final id = o.uri.queryParameters['bvid'] ?? '';
    if (o.uri.path.contains('ranking')) {
      data = {'list': [for (var i = 0; i < 100; i++) {'bvid': _id(5000 + i), 'title': '排行榜第 $i 首 測試曲名 Song Title $i', 'owner': {'name': '作者 $i'}, 'duration': 200 + i, 'videos': 1, 'pic': 'http://127.0.0.1:$_port/cover/$i.jpg', 'stat': {'view': 123456 * (100 - i)}}]};
    } else if (o.uri.path.contains('pagelist')) {
      data = [{'cid': 1, 'page': 1, 'part': 'p', 'duration': 600}];
    } else if (o.uri.path.contains('playurl')) {
      final seg = jsonDecode(Platform.environment['PERF_SEG']!) as Map<String, dynamic>;
      data = {'dash': {'audio': [{'baseUrl': 'http://127.0.0.1:$_port/audio/$id.m4s?deadline=4102444800', 'bandwidth': 134695, 'codecs': 'mp4a.40.2', 'SegmentBase': {'Initialization': seg['init'], 'indexRange': seg['index']}}]}};
    }
    return ResponseBody.fromString(jsonEncode({'code': data == null ? -404 : 0, 'message': '0', 'data': data}), 200, headers: {'content-type': ['application/json']});
  }
  @override
  void close({bool force = false}) {}
}

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final frames = <ui.FrameTiming>[];
  binding.addTimingsCallback(frames.addAll);
  final data = await appDataDirectory();
  if (scratchDataName.isEmpty) exit(2);
  keepCoverCacheIn(data);
  final log = await Log.open(logDirectory(data), minimumLevel: LogLevel.info);
  await configureAudioSession(log);
  final storage = await openStorage(await databaseFile(data), log);
  final media = await createMediaControls(log, notificationChannelName: 'x');
  runApp(buildRoot(overrides: [
    logProvider.overrideWithValue(log),
    appDatabaseProvider.overrideWithValue(storage.database),
    savedQueueProvider.overrideWithValue(null),
    savedSettingsProvider.overrideWithValue({'appearance.theme': 'dark', if (Platform.environment['PERF_GLASS'] case final g?) 'appearance.glass': g}),
    storageNoticeProvider.overrideWithValue(null),
    mediaControlsProvider.overrideWithValue(media),
    pluginHostProvider.overrideWith((ref) async => PluginHost(bundles: await loadBundledPlugins(rootBundle), log: log, httpAdapter: _Api())),
    audioBackendOverride(() => createAudioBackend(log)),
  ]));
  binding.addPostFrameCallback((_) => out('first_frame_built', {}));
  await binding.waitUntilFirstFrameRasterized;
  out('first_frame', {});
  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
  await wait(2500);
  final only = (Platform.environment['PERF_ONLY'] ?? '').split(',').where((s) => s.isNotEmpty).toSet();
  bool want(String s) => only.isEmpty || only.contains(s);

  Element? find(bool Function(Widget) t) {
    Element? hit;
    void visit(Element e) { if (hit != null) return; if (t(e.widget)) { hit = e; return; } e.visitChildren(visit); }
    binding.rootElement!.visitChildren(visit);
    return hit;
  }
  final container = ProviderScope.containerOf(find((w) => w is FmpApp)!);
  GoRouter router() => GoRouter.of(find((w) => w is Navigator && w.key != null)!);

  Future<void> seg(String name, Future<void> Function() body) async {
    await wait(300); frames.clear();
    out('begin', {'name': name}); final w = Stopwatch()..start();
    await body(); final ms = w.elapsedMilliseconds;
    await wait(200); // FrameTiming 每 100 ms 送一批
    List<int> col(int Function(ui.FrameTiming) f) => frames.map(f).toList()..sort();
    int pct(List<int> l, double p) => l.isEmpty ? 0 : l[((l.length - 1) * p).round()];
    final b = col((f) => f.buildDuration.inMicroseconds), r = col((f) => f.rasterDuration.inMicroseconds), t = col((f) => f.totalSpan.inMicroseconds);
    out('end', {'name': name, 'ms': ms, 'frames': frames.length, 'fps': (frames.length * 1000 / ms * 10).round() / 10,
      'build_p50': pct(b, .5), 'build_p90': pct(b, .9), 'build_max': pct(b, 1), 'raster_p50': pct(r, .5), 'raster_p90': pct(r, .9), 'raster_max': pct(r, 1),
      'over16': frames.where((f) => f.buildDuration.inMicroseconds > 16700 || f.rasterDuration.inMicroseconds > 16700).length,
      'over8': frames.where((f) => f.buildDuration.inMicroseconds > 8300 || f.rasterDuration.inMicroseconds > 8300).length, 'total_p90': pct(t, .9)});
  }
  Future<void> scroll(int ms) async {
    final view = binding.platformDispatcher.views.first; final size = view.physicalSize / view.devicePixelRatio;
    final at = Offset(size.width * .45, size.height * .5); final w = Stopwatch()..start();
    while (w.elapsedMilliseconds < ms) {
      final down = (w.elapsedMilliseconds ~/ 1000).isEven;
      binding.handlePointerEvent(PointerScrollEvent(viewId: view.viewId, position: at, scrollDelta: Offset(0, down ? 28 : -28)));
      await wait(8);
    }
  }
  final view = binding.platformDispatcher.views.first;
  out('env', {'size': '${(view.physicalSize / view.devicePixelRatio).width}x${(view.physicalSize / view.devicePixelRatio).height}', 'dpr': view.devicePixelRatio, 'hz': view.display.refreshRate, 'life': '${SchedulerBinding.instance.lifecycleState}'});
  final tracks = [for (var i = 0; i < 1200; i++) Track(ref: TrackRef(pluginId: 'bilibili', trackId: _id(i)), title: '佇列第 $i 首 很長的測試曲名 with English title $i', author: '作者 $i', duration: const Duration(seconds: 600), coverUrl: 'http://127.0.0.1:$_port/cover/${i % 100}.jpg', coverLargeUrl: 'http://127.0.0.1:$_port/cover/${i % 100}.jpg')];

  if (Platform.environment['PERF_SOAK'] case final n?) {
    final q = container.read(queueProvider.notifier);
    await q.add(tracks); await wait(1000);
    // 暖身一輪（圖片快取與字型填滿），之後每輪：換 25 首、開關播放頁 3 次、換頁 4 次，再量一次。
    for (var r = 0; r <= int.parse(n); r++) {
      await seg('soak_$r', () async {
        for (var i = 0; i < 25; i++) { unawaited(q.next()); await wait(150); }
        for (var i = 0; i < 3; i++) { unawaited(router().push(playerPath)); await wait(350); router().pop(); await wait(250); }
        for (var i = 0; i < 2; i++) { router().go(Destination.queue.path); await wait(200); router().go(Destination.home.path); await wait(200); }
        await wait(300);
      });
      final s = container.read(playbackProvider);
      out('note', {'r': r, 'at': '${s?.track.ref.trackId}', 'status': '${s?.status}', 'img_mb': PaintingBinding.instance.imageCache.currentSizeBytes ~/ 1000000, 'imgs': PaintingBinding.instance.imageCache.currentSize, 'rss_mb': ProcessInfo.currentRss ~/ 1000000});
    }
    out('done', {}); await wait(100); exit(0);
  }

  if (want('idle')) await seg('home_idle_silent', () => wait(4000));
  if (want('home_scroll')) await seg('home_scroll', () => scroll(4000));
  Future<int> tap(Future<void> Function() go, String id) async {
    final w = Stopwatch()..start(); unawaited(go());
    while (true) { final s = container.read(playbackProvider); if (s?.track.ref.trackId == id && s!.status == PlaybackStatus.playing && s.position > Duration.zero) break; if (w.elapsedMilliseconds > 5000) { out('note', {'state': '$s'}); return -1; } await wait(2); }
    return w.elapsedMilliseconds;
  }
  final q = container.read(queueProvider.notifier);
  out('tap', {'name': 'tap_to_sound', 'ms': await tap(() => q.add(tracks), _id(0))});
  await wait(1500);
  out('tap', {'name': 'next_to_sound', 'ms': await tap(q.next, _id(1))});
  out('tap', {'name': 'jump_to_sound', 'ms': await tap(() => q.playAt(50), _id(50))});
  if (want('home_play')) await seg('home_playing', () => wait(5000));
  router().go(Destination.queue.path); await wait(800);
  if (want('queue_scroll')) await seg('queue1200_scroll', () => scroll(4000));
  if (want('queue_play')) await seg('queue_playing', () => wait(4000));
  router().go(Destination.home.path); await wait(600);
  if (want('player_toggle')) await seg('player_open_close_x3', () async { for (var i = 0; i < 3; i++) { unawaited(router().push(playerPath)); await wait(800); router().pop(); await wait(700); } });
  unawaited(router().push(playerPath)); await wait(1200);
  if (want('player_play')) await seg('player_playing', () => wait(6000));
  await container.read(playbackProvider.notifier).pause(); await wait(300);
  if (want('player_pause')) await seg('player_paused', () => wait(6000));
  router().pop(); await wait(800);
  if (want('home_pause')) await seg('home_paused', () => wait(4000));
  out('done', {});
  await wait(100);
  exit(0);
}
