// 調玻璃與量幀時間用的入口（不進 repo）：真的外殼與首頁，資料是假的，封面
// 從本機的 http 伺服器拿。用 http://127.0.0.1:<port>/<指令> 操作，不碰游標。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/glass/glass_effect.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const port = int.fromEnvironment('LAB_PORT', defaultValue: 47991);
const covers = 'http://127.0.0.1:47990';

final charts = FakeCharts();
final playback = FakePlayback();
final queue = FakeQueue();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = Directory.systemTemp.createTempSync('fmp_glass_lab_');
  final log = await Log.open(dir, minimumLevel: LogLevel.info);
  final host = PluginHost(
    bundles: await loadBundledPlugins(rootBundle),
    log: log,
  );
  runApp(
    buildRoot(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => host),
        chartsProvider.overrideWith(() => charts),
        playbackProvider.overrideWith(() => playback),
        queueProvider.overrideWith(() => queue),
        coverImageLoaderProvider.overrideWithValue(NetworkImage.new),
        // 重現修正前的樣子：不能折射的裝置也照走折射級。
        if (Platform.environment['LAB_FORCE_REFRACT'] == '1')
          glassCanRefractProvider.overrideWithValue(true),
      ],
    ),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  unawaited(() async {
    await for (final request in server) {
      String body;
      try {
        body = await command(request.uri);
      } catch (e, s) {
        body = 'ERROR $e\n$s';
      }
      request.response.headers.contentType = ContentType.text;
      request.response.write('$body\n');
      await request.response.close();
    }
  }());
}

Element get root => WidgetsBinding.instance.rootElement!;

Iterable<Element> all(bool Function(Element e) test) sync* {
  final stack = <Element>[root];
  while (stack.isNotEmpty) {
    final e = stack.removeLast();
    if (test(e)) yield e;
    final kids = <Element>[];
    e.visitChildren(kids.add);
    stack.addAll(kids.reversed);
  }
}

ProviderContainer get container => ProviderScope.containerOf(
  all((e) => e.widget is Navigator).first,
);

List<ScrollPosition> scrolls(Axis axis) => [
  for (final e in all((e) => e is StatefulElement && e.state is ScrollableState))
    if ((e as StatefulElement).state case final ScrollableState s
        when axisDirectionToAxis(s.axisDirection) == axis &&
            s.position.hasContentDimensions)
      s.position,
];

/// 首頁直的捲動：最寬的那個。
ScrollPosition get page => scrolls(Axis.vertical).reduce(
  (a, b) =>
      (a.context.storageContext.size?.width ?? 0) >=
          (b.context.storageContext.size?.width ?? 0)
      ? a
      : b,
);

Future<String> command(Uri uri) async {
  final q = uri.queryParameters;
  switch (uri.path) {
    case '/demo':
      final manifest = (await container.read(pluginHostProvider.future)).plugins
          .firstWhere(
            (p) => p.manifest.capabilities.contains(PluginCapability.charts),
          )
          .manifest;
      final names = (q['covers'] ?? '').split(',');
      final titles = jsonDecode(q['titles'] ?? '{}') as Map<String, dynamic>;
      Track track(int i, String name) => Track(
        ref: TrackRef(pluginId: manifest.id, trackId: 'demo$i'),
        title: (titles[name]?[0] as String?) ?? '示範歌曲 ${i + 1}',
        author: (titles[name]?[1] as String?) ?? '示範作者',
        duration: Duration(seconds: 180 + i * 37),
        coverUrl: '$covers/$name',
        url: 'https://example.com/$i',
      );
      final tracks = [for (final (i, n) in names.indexed) track(i, n)];
      charts.show(
        ChartsState(
          sources: [
            SourceChart(
              manifest: manifest,
              chart: Chart(
                tracks: tracks.take(10).toList(),
                fetchedAt: DateTime.now(),
              ),
            ),
          ],
        ),
      );
      final playing = int.parse(q['playing'] ?? '${tracks.length - 1}');
      queue.show(Queue.empty.add(tracks).jumpTo(0));
      playback.set(
        PlaybackState(
          track: tracks[playing],
          status: PlaybackStatus.playing,
          position: const Duration(minutes: 1, seconds: 36),
          duration: const Duration(minutes: 4, seconds: 12),
        ),
      );
    case '/theme':
      container
          .read(themeModeProvider.notifier)
          .set(ThemeMode.values.byName(q['m']!));
    case '/tier':
      container
          .read(glassEffectProvider.notifier)
          .set(GlassTier.values.byName(q['t']!));
    case '/go':
      final context = all((e) => e.widget is Navigator).first;
      GoRouter.of(all((e) => e.widget is Scaffold).first).go(q['p']!);
      return '$context';
    case '/y':
      final p = page;
      p.jumpTo(
        q['v'] == 'max' ? p.maxScrollExtent : double.parse(q['v'] ?? '0'),
      );
      return 'y ${p.pixels} of ${p.maxScrollExtent}';
    case '/x':
      final all = scrolls(Axis.horizontal);
      for (final p in all) {
        p.jumpTo(
          double.parse(q['v'] ?? '0').clamp(0.0, p.maxScrollExtent),
        );
      }
      return 'x ${all.map((p) => '${p.pixels} of ${p.maxScrollExtent}')}';
    case '/panel':
      for (final e in all((e) => e.widget is PlainIconButton)) {
        final b = e.widget as PlainIconButton;
        if (b.size == 32) {
          b.onTap();
          return 'toggled ${b.tooltip}';
        }
      }
      return 'no panel button';
    case '/hover':
      GestureBinding.instance.handlePointerEvent(
        PointerHoverEvent(
          kind: PointerDeviceKind.mouse,
          device: 77,
          position: Offset(double.parse(q['x']!), double.parse(q['y']!)),
        ),
      );
    case '/tab':
      // 視窗在背景，Flutter 會暫停焦點；當成在前景。
      // ignore: invalid_use_of_protected_member
      WidgetsBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      void put(KeyEvent e) {
        HardwareKeyboard.instance.handleKeyEvent(e);
        // ignore: deprecated_member_use
        ServicesBinding.instance.keyEventManager.keyMessageHandler!(
          // ignore: deprecated_member_use
          KeyMessage([e], null),
        );
      }
      const shift = (PhysicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftLeft);
      const tab = (PhysicalKeyboardKey.tab, LogicalKeyboardKey.tab);
      KeyEvent down((PhysicalKeyboardKey, LogicalKeyboardKey) k) =>
          KeyDownEvent(physicalKey: k.$1, logicalKey: k.$2, timeStamp: Duration.zero);
      KeyEvent up((PhysicalKeyboardKey, LogicalKeyboardKey) k) =>
          KeyUpEvent(physicalKey: k.$1, logicalKey: k.$2, timeStamp: Duration.zero);
      if (q['back'] == '1') put(down(shift));
      put(down(tab));
      put(up(tab));
      if (q['back'] == '1') put(up(shift));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      for (final e in all((e) => e.widget is FocusRing && (e.widget as FocusRing).visible)) {
        final box = e.renderObject! as RenderBox;
        final r = box.localToGlobal(Offset.zero) & box.size;
        String? text;
        void find(Element c) {
          if (text != null) return;
          if (c.widget case final Text t) text = t.data;
          c.visitChildren(find);
        }
        e.visitChildren(find);
        var inShelf = false;
        e.visitAncestorElements((a) {
          if (a.widget.key == const Key('cover-shelf')) inShelf = true;
          return !inShelf;
        });
        return '${inShelf ? 'cover' : 'other'} (${r.left.round()},${r.top.round()})-(${r.right.round()},${r.bottom.round()}) $text';
      }
      return 'no ring: ${FocusManager.instance.primaryFocus?.debugLabel}';
    case '/frame':
      SchedulerBinding.instance.scheduleFrame();
      await SchedulerBinding.instance.endOfFrame.timeout(
        const Duration(seconds: 3),
      );
      return 'ok';
    case '/tier-drawn':
      return '${container.read(drawnGlassTierProvider)} shader filter: ${ImageFilter.isShaderFilterSupported}';
    case '/size':
      final view = PlatformDispatcher.instance.views.first;
      return '${view.physicalSize / view.devicePixelRatio} '
          '@${view.devicePixelRatio} hz ${view.display.refreshRate}';
    case '/perf':
      return perf(
        seconds: double.parse(q['s'] ?? '8'),
        distance: double.parse(q['d'] ?? '200'),
        speed: double.parse(q['v'] ?? '800'),
        horizontal: q['axis'] == 'x',
      );
    default:
      return 'unknown ${uri.path}';
  }
  await Future<void>.delayed(const Duration(milliseconds: 50));
  return 'ok';
}

/// 來回捲 [distance]、每秒 [speed]，記每一幀的時間。
Future<String> perf({
  required double seconds,
  required double distance,
  required double speed,
  required bool horizontal,
}) async {
  final p = horizontal ? scrolls(Axis.horizontal).first : page;
  final reach = distance.clamp(0.0, p.maxScrollExtent);
  final timings = <FrameTiming>[];
  final ticks = <(int, double, double)>[];
  void collect(List<FrameTiming> t) => timings.addAll(t);
  final done = Completer<void>();
  Duration? start;
  void tick(Duration now) {
    start ??= now;
    final t = (now - start!).inMicroseconds / 1e6;
    if (t >= seconds) {
      done.complete();
      return;
    }
    final period = 2 * reach / speed;
    final phase = (t % period) / period;
    p.jumpTo(reach * (phase < .5 ? phase * 2 : 2 - phase * 2));
    ticks.add((SchedulerBinding.instance.currentSystemFrameTimeStamp.inMicroseconds, p.pixels, phase));
    SchedulerBinding.instance.scheduleFrameCallback(tick);
  }

  // 先熱身一秒，編 shader 與解碼封面不算進去。
  SchedulerBinding.instance.addTimingsCallback(collect);
  SchedulerBinding.instance.scheduleFrameCallback(tick);
  await done.future;
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  SchedulerBinding.instance.removeTimingsCallback(collect);
  final first = timings.first.timestampInMicroseconds(FramePhase.vsyncStart);
  final kept = [
    for (final t in timings)
      // 前一秒熱身不算；捲完之後畫面靜止，那段空檔也不算。
      if (t.timestampInMicroseconds(FramePhase.vsyncStart) - first > 1000000 &&
          t.timestampInMicroseconds(FramePhase.vsyncStart) <= ticks.last.$1)
        t,
  ];
  final view = PlatformDispatcher.instance.views.first;
  final hz = view.display.refreshRate;
  final budget = 1e6 / hz;
  Map<String, Object> stats(Duration Function(FrameTiming t) of) {
    final v = [for (final t in kept) of(t).inMicroseconds / 1000]..sort();
    double at(double f) => v[(f * (v.length - 1)).round()];
    return {
      'p50': at(.5),
      'p90': at(.9),
      'p99': at(.99),
      'max': v.last,
      'over_budget': v.where((x) => x * 1000 > budget).length,
      'over_16.7ms': v.where((x) => x > 16.7).length,
    };
  }

  // 兩幀開始顯示的間隔超過 1.5 個更新週期，中間就有掉的。
  var dropped = 0;
  final gaps = <String>[];
  for (var i = 1; i < kept.length; i++) {
    final gap =
        kept[i].timestampInMicroseconds(FramePhase.vsyncStart) -
        kept[i - 1].timestampInMicroseconds(FramePhase.vsyncStart);
    final missed = (gap / budget).round() - 1;
    dropped += missed;
    if (missed > 0) {
      final from = kept[i - 1].timestampInMicroseconds(FramePhase.vsyncStart);
      final to = kept[i].timestampInMicroseconds(FramePhase.vsyncStart);
      final inside = [for (final t in ticks) if (t.$1 > from + 500 && t.$1 < to - 500) t];
      gaps.add('missed $missed, frames begun meanwhile ${inside.length}, at offset '
          '${ticks.lastWhere((t) => t.$1 <= from + 500, orElse: () => ticks.first).$2.toStringAsFixed(0)} '
          'phase ${ticks.lastWhere((t) => t.$1 <= from + 500, orElse: () => ticks.first).$3.toStringAsFixed(2)}');
    }
  }
  return const JsonEncoder.withIndent('  ').convert({
    'axis': horizontal ? 'x' : 'y',
    'distance': reach,
    'speed': speed,
    'window': '${view.physicalSize / view.devicePixelRatio}',
    'hz': hz,
    'frames': kept.length,
    'dropped': dropped,
    'gaps': gaps,
    'build_ms': stats((t) => t.buildDuration),
    'raster_ms': stats((t) => t.rasterDuration),
  });
}

class FakeCharts extends Charts {
  @override
  ChartsState build() => const ChartsState();
  void show(ChartsState value) => state = value;
  @override
  Future<void> refreshStale() async {}
  @override
  Future<void> refresh({String? only}) async {}
}

class FakePlayback extends Playback {
  @override
  PlaybackState? build() => null;
  void set(PlaybackState value) => state = value;
  @override
  Future<void> playPause() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  void preloadNext(Track? track) {}
}

class FakeQueue extends QueueController {
  @override
  Queue build() => Queue.empty;
  void show(Queue value) => state = value;
}
