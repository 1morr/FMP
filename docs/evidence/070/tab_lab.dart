// 票 070 的試驗入口：真的外殼與導覽，資料是假的，不聯網、不出聲。
// 用 http://127.0.0.1:<LAB_PORT>/<指令> 操作，手勢直接送進 Flutter，不碰游標。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/phone_dock.dart';
import 'package:material_ui/material_ui.dart';

const port = int.fromEnvironment('LAB_PORT', defaultValue: 47991);

final charts = FakeCharts();
final playback = FakePlayback();
final queue = FakeQueue();
late final List<Uint8List> covers;
late final Widget appRoot;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dir = Directory.systemTemp.createTempSync('fmp_tab_lab_');
  final log = await Log.open(dir, minimumLevel: LogLevel.info);
  final host = PluginHost(
    bundles: await loadBundledPlugins(rootBundle),
    log: log,
  );
  covers = [for (var i = 0; i < 8; i++) await _cover(i)];
  appRoot = buildRoot(
    overrides: [
      logProvider.overrideWithValue(log),
      pluginHostProvider.overrideWith((_) => host),
      chartsProvider.overrideWith(() => charts),
      playbackProvider.overrideWith(() => playback),
      queueProvider.overrideWith(() => queue),
      coverImageLoaderProvider.overrideWithValue(
        (url) => MemoryImage(covers[int.parse(url) % covers.length]),
      ),
    ],
  );
  runApp(appRoot);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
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
}

Element? find(bool Function(Element e) test) {
  final stack = <Element>[WidgetsBinding.instance.rootElement!];
  while (stack.isNotEmpty) {
    final e = stack.removeLast();
    if (test(e)) return e;
    e.visitChildren(stack.add);
  }
  return null;
}

ProviderContainer get container =>
    ProviderScope.containerOf(find((e) => e.widget is Navigator)!);

/// 導覽的框，螢幕座標。
Rect get bar {
  final dock = find((e) => e.widget is PhoneDock)!.renderObject! as RenderBox;
  final size = dock.size;
  final lift =
      (MediaQuery.of(find((e) => e.widget is PhoneDock)!).viewPadding.bottom -
              34)
          .clamp(0.0, 999.0);
  return dock.localToGlobal(Offset(14, size.height - lift - 160 + 88)) &
      Size(size.width - 100, 62);
}

Offset at(double tab) {
  final r = bar;
  final w = (r.width - 8) / Destination.tabs.length;
  return Offset(r.left + 4 + w * (tab + .5), r.center.dy);
}

int _pointer = 100;

/// 從 [from] 按下、停 [hold]、用 [ms] 移到 [to]、停 [rest]，再放開或被收走。
/// 每一格送一次位置（跟著 timeDilation 變慢）。
Future<void> drag(
  double from,
  double to, {
  required int ms,
  int hold = 0,
  int rest = 0,
  String end = 'up',
}) async {
  final id = ++_pointer;
  final send = GestureBinding.instance.handlePointerEvent;
  final slow = timeDilation;
  send(PointerDownEvent(pointer: id, position: at(from)));
  if (hold > 0)
    await Future<void>.delayed(Duration(milliseconds: (hold * slow).round()));
  final clock = Stopwatch()..start();
  var last = at(from);
  while (true) {
    await SchedulerBinding.instance.endOfFrame;
    final t = (clock.elapsedMilliseconds / (ms * slow)).clamp(0.0, 1.0);
    final p = Offset.lerp(at(from), at(to), Curves.easeInOut.transform(t))!;
    send(PointerMoveEvent(pointer: id, position: p, delta: p - last));
    last = p;
    SchedulerBinding.instance.scheduleFrame();
    if (t >= 1) break;
  }
  if (rest > 0)
    await Future<void>.delayed(Duration(milliseconds: (rest * slow).round()));
  if (end == 'up') send(PointerUpEvent(pointer: id, position: last));
  if (end == 'cancel') send(PointerCancelEvent(pointer: id, position: last));
}

void tap(double tab) {
  final id = ++_pointer;
  GestureBinding.instance.handlePointerEvent(
    PointerDownEvent(pointer: id, position: at(tab)),
  );
  GestureBinding.instance.handlePointerEvent(
    PointerUpEvent(pointer: id, position: at(tab)),
  );
}

Future<String> command(Uri uri) async {
  final q = uri.queryParameters;
  double n(String key, double or) => double.parse(q[key] ?? '$or');
  switch (uri.path) {
    case '/demo':
      container.read(queueProvider);
      container.read(playbackProvider);
      final manifest = (await container.read(pluginHostProvider.future))
          .plugins
          .first
          .manifest;
      final tracks = [
        for (var i = 0; i < 24; i++)
          Track(
            ref: TrackRef(pluginId: manifest.id, trackId: 'demo$i'),
            title: '示範歌曲 ${i + 1}',
            author: '示範作者',
            duration: Duration(seconds: 180 + i * 7),
            coverUrl: '$i',
            url: 'https://example.com/$i',
          ),
      ];
      charts.show(
        ChartsState(
          sources: [
            SourceChart(
              manifest: manifest,
              chart: Chart(tracks: tracks, fetchedAt: DateTime.now()),
            ),
          ],
        ),
      );
      queue.show(Queue.empty.add(tracks).jumpTo(0));
      playback.set(
        PlaybackState(
          track: tracks.first,
          status: PlaybackStatus.paused,
          position: const Duration(minutes: 1),
          duration: const Duration(minutes: 4),
        ),
      );
    case '/app':
      runApp(appRoot);
    case '/bench':
      // 整片單色（c=ffffff）或封面（c=cover）墊在真的 dock 底下。
      runApp(
        Bench(
          key: UniqueKey(),
          spec: q['c']!,
          dark: q['m'] != 'light',
          reduced: q['r'] == '1',
          tier: GlassTier.values.byName(q['t'] ?? 'refract'),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    case '/theme':
      container
          .read(themeModeProvider.notifier)
          .set(ThemeMode.values.byName(q['m']!));
    case '/tier':
      container
          .read(glassEffectProvider.notifier)
          .set(GlassTier.values.byName(q['t']!));
    case '/release':
      GestureBinding.instance.handlePointerEvent(
        PointerUpEvent(pointer: _pointer, position: at(n('at', 0))),
      );
    case '/slow':
      timeDilation = n('v', 1);
    case '/drag':
      await drag(
        n('from', 0),
        n('to', 2),
        ms: n('ms', 500).round(),
        hold: n('hold', 0).round(),
        rest: n('rest', 0).round(),
        end: q['end'] ?? 'up',
      );
    case '/tap':
      tap(n('tab', 1));
    case '/bar':
      final v = ui.PlatformDispatcher.instance.views.first;
      return jsonEncode({
        'bar': [bar.left, bar.top, bar.width, bar.height],
        'dpr': v.devicePixelRatio,
        'hz': v.display.refreshRate,
        'size': '${v.physicalSize}',
        'tier': '${container.read(drawnGlassTierProvider)}',
        'reduced': FmpMotion.reduced(find((e) => e.widget is PhoneDock)!),
      });
    case '/perf':
      return perf(q['kind']!, rounds: n('n', 8).round());
    default:
      return 'unknown ${uri.path}';
  }
  await Future<void>.delayed(const Duration(milliseconds: 50));
  return 'ok';
}

/// 來回換頁 [rounds] 次（tap 或 drag），記手勢開始到落定之間的每一幀。
Future<String> perf(String kind, {required int rounds}) async {
  final timings = <FrameTiming>[];
  void collect(List<FrameTiming> t) => timings.addAll(t);
  Future<void> once(int i) async {
    final (from, to) = i.isEven ? (0.0, 2.0) : (2.0, 0.0);
    if (kind == 'tap') {
      tap(to);
      await Future<void>.delayed(const Duration(milliseconds: 1000));
    } else {
      await drag(from, to, ms: 500);
      await Future<void>.delayed(const Duration(milliseconds: 1000));
    }
  }

  // 先各走一趟，編 shader 不算進去。
  await once(0);
  await once(1);
  SchedulerBinding.instance.addTimingsCallback(collect);
  for (var i = 0; i < rounds; i++) {
    await once(i);
  }
  await Future<void>.delayed(const Duration(milliseconds: 1200));
  SchedulerBinding.instance.removeTimingsCallback(collect);
  final hz = ui.PlatformDispatcher.instance.views.first.display.refreshRate;
  final budget = 1e6 / hz;
  Map<String, Object> stats(Duration Function(FrameTiming) of) {
    final v = [for (final t in timings) of(t).inMicroseconds / 1000]..sort();
    double pick(double f) => v[(f * (v.length - 1)).round()];
    return {
      'p50': pick(.5),
      'p90': pick(.9),
      'p99': pick(.99),
      'over': v.where((x) => x * 1000 > budget).length,
    };
  }

  return jsonEncode({
    'kind': kind,
    'hz': hz,
    'frames': timings.length,
    'build': stats((t) => t.buildDuration),
    'raster': stats((t) => t.rasterDuration),
  });
}

class Bench extends StatefulWidget {
  const Bench({
    super.key,
    required this.spec,
    required this.dark,
    this.reduced = false,
    required this.tier,
  });
  final String spec;
  final bool dark;
  final bool reduced;
  final GlassTier tier;
  @override
  State<Bench> createState() => _BenchState();
}

class _BenchState extends State<Bench> {
  Destination current = Destination.home;
  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      glassEffectProvider.overrideWith(() => FixedTier(widget.tier)),
      playbackProvider.overrideWith(FakePlayback.new),
      queueProvider.overrideWith(FakeQueue.new),
    ],
    child: TranslationProvider(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(
          brightness: widget.dark ? Brightness.dark : Brightness.light,
          density: Density.touch,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: widget.reduced),
          child: child!,
        ),
        home: Scaffold(
          body: GlassStage(
            background: widget.spec == 'cover'
                ? GridView.count(
                    padding: EdgeInsets.zero,
                    crossAxisCount: 4,
                    children: [
                      for (var i = 0; i < 64; i++)
                        Image.memory(covers[i % 8], fit: BoxFit.cover),
                    ],
                  )
                : ColoredBox(
                    color: Color(
                      0xFF000000 | int.parse(widget.spec, radix: 16),
                    ),
                    child: const SizedBox.expand(),
                  ),
            child: PhoneDock(
              current: current,
              lastTab: Destination.home,
              onTab: (d) => setState(() => current = d),
              onSearch: () {},
              onLeaveSearch: () {},
            ),
          ),
        ),
      ),
    ),
  );
}

class FixedTier extends GlassEffect {
  FixedTier(this.tier);
  final GlassTier tier;
  @override
  GlassTier build() => tier;
}

Future<Uint8List> _cover(int i) async {
  final recorder = ui.PictureRecorder();
  final hue = (i * 47.0 + 20) % 360;
  Color color(double turn, double light) =>
      HSLColor.fromAHSL(1, (hue + turn) % 360, .55, light).toColor();
  Canvas(recorder)
    ..drawRect(
      const Rect.fromLTWH(0, 0, 400, 400),
      Paint()..color = color(0, .42),
    )
    ..drawCircle(const Offset(290, 130), 110, Paint()..color = color(40, .68))
    ..drawRect(
      const Rect.fromLTWH(0, 280, 400, 120),
      Paint()..color = color(200, .3),
    );
  final image = await recorder.endRecording().toImage(400, 400);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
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
