// 票 076 的試驗入口（macOS）：真的外殼與選單，資料是假的，不聯網、不出聲。視窗
// 幾乎透明、不收滑鼠、不搶前景；用 http://127.0.0.1:47991/<指令> 操作，點擊直接
// 送進 Flutter，不碰游標。怎麼跑見同一個目錄的 README.md。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/confirm_dialog.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/toast/toast.dart';
import 'package:fmp/ui/toast/toast_layer.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/tool/perf/mac_process.dart';

const port = 47991;

final charts = FakeCharts();
final playback = FakePlayback();
final queue = FakeQueue();
final window = MacWindow.main();
final reduced = ValueNotifier(false);
final pictures = <String, Uint8List>{};
final covers = <int, Uint8List>{};
var tracks = <Track>[];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final log = await Log.open(
    Directory.systemTemp.createTempSync('fmp_menu_lab_'),
    minimumLevel: LogLevel.info,
  );
  final host = PluginHost(
    bundles: await loadBundledPlugins(rootBundle),
    log: log,
  );
  pictures['white'] = await _solid(const Color(0xFFFFFFFF));
  pictures['black'] = await _solid(const Color(0xFF000000));
  for (var i = 0; i < 8; i++) {
    covers[i] = await _cover(i);
  }
  pictures['color'] = covers[7]!;

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  unawaited(() async {
    await for (final request in server) {
      try {
        if (request.uri.path.startsWith('/cover/')) {
          // 封面走真的 http，載入失敗也是真的失敗：/cover/<組>/<第幾張>[/large]。
          final [_, set, index, ...rest] = request.uri.pathSegments;
          if (set == 'broken' && rest.isNotEmpty) {
            request.response.statusCode = 404;
          } else {
            request.response.headers.contentType = ContentType('image', 'png');
            request.response.add(
              pictures[set] ?? covers[int.parse(index) % 8]!,
            );
          }
        } else {
          final reply = await command(request.uri);
          if (reply is Uint8List) {
            request.response.add(reply);
          } else {
            request.response.headers.contentType = ContentType(
              'text',
              'plain',
              charset: 'utf-8',
            );
            request.response.write('$reply\n');
          }
        }
      } on Object catch (e, s) {
        request.response.write('ERROR $e\n$s');
      }
      await request.response.close();
    }
  }());

  final app = buildRoot(
    overrides: [
      logProvider.overrideWithValue(log),
      pluginHostProvider.overrideWith((_) => host),
      chartsProvider.overrideWith(() => charts),
      playbackProvider.overrideWith(() => playback),
      queueProvider.overrideWith(() => queue),
      coverImageLoaderProvider.overrideWithValue(NetworkImage.new),
    ],
  );
  runApp(
    Builder(
      builder: (context) => MediaQuery.fromView(
        view: View.of(context),
        child: ValueListenableBuilder(
          valueListenable: reduced,
          builder: (context, value, _) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: value),
            child: app,
          ),
        ),
      ),
    ),
  );
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  window.floatUnseen();
  WidgetsBinding.instance.handleAppLifecycleStateChanged(
    AppLifecycleState.resumed,
  );
}

Iterable<Element> all(bool Function(Element e) test) sync* {
  final stack = <Element>[WidgetsBinding.instance.rootElement!];
  while (stack.isNotEmpty) {
    final e = stack.removeLast();
    if (test(e)) yield e;
    final kids = <Element>[];
    e.visitChildren(kids.add);
    stack.addAll(kids.reversed);
  }
}

Element get navigator => all((e) => e.widget is Navigator).first;
ProviderContainer get container => ProviderScope.containerOf(navigator);

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> settle() async {
  for (var i = 0; i < 3; i++) {
    SchedulerBinding.instance.scheduleFrame();
    await SchedulerBinding.instance.endOfFrame;
  }
}

void _send(PointerEvent event) =>
    GestureBinding.instance.handlePointerEvent(event);
int get _view => ui.PlatformDispatcher.instance.views.first.viewId;
int _pointer = 100;

void click(Offset at, {bool right = false, bool touch = false}) {
  final id = ++_pointer;
  final kind = touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse;
  _send(
    PointerDownEvent(
      viewId: _view,
      pointer: id,
      position: at,
      kind: kind,
      buttons: right ? kSecondaryButton : kPrimaryButton,
    ),
  );
  _send(PointerUpEvent(viewId: _view, pointer: id, position: at, kind: kind));
}

void hover(Offset at) => _send(
  PointerHoverEvent(
    viewId: _view,
    position: at,
    device: 77,
    kind: PointerDeviceKind.mouse,
  ),
);

/// 畫面上看得到的字：內容與位置。
List<({String text, Rect rect})> texts() => [
  for (final e in all((e) => e.widget is RichText))
    if (e.renderObject case final RenderParagraph box
        when box.attached && box.hasSize && !box.size.isEmpty)
      (
        text: (e.widget as RichText).text.toPlainText(),
        rect: MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        ),
      ),
];

Offset _where(Map<String, String> q) {
  if (q['text'] case final text?) {
    final found = texts().where((t) => t.text.contains(text));
    if (found.isEmpty) throw StateError('no text $text');
    return (q['first'] == '1' ? found.first : found.last).rect.center;
  }
  return Offset(double.parse(q['x']!), double.parse(q['y']!));
}

/// 目前的畫面，由引擎畫成圖：和視窗的透明度、被不被蓋住無關。
Future<Uint8List> shot() async {
  final view = RendererBinding.instance.renderViews.first;
  final size = view.flutterView.physicalSize;
  // ignore: invalid_use_of_protected_member
  final scene = view.layer!.buildScene(ui.SceneBuilder());
  final image = await scene.toImage(size.width.round(), size.height.round());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  scene.dispose();
  image.dispose();
  return bytes!.buffer.asUint8List();
}

Future<Object> command(Uri uri) async {
  final q = uri.queryParameters;
  switch (uri.path) {
    case '/shot':
      return shot();
    case '/texts':
      return jsonEncode([
        for (final t in texts())
          {
            'text': t.text,
            'rect': [t.rect.left, t.rect.top, t.rect.right, t.rect.bottom],
          },
      ]);
    case '/info':
      final view = ui.PlatformDispatcher.instance.views.first;
      return jsonEncode({
        'pid': pid,
        'size': '${view.physicalSize / view.devicePixelRatio}',
        'dpr': view.devicePixelRatio,
        'hz': view.display.refreshRate,
        'tier': '${container.read(drawnGlassTierProvider)}',
      });
    case '/size':
      window.resize(0, double.parse(q['w']!), double.parse(q['h']!));
      await wait(400);
    case '/demo':
      await demo(q['covers'] ?? 'mixed');
    case '/theme':
      container
          .read(themeModeProvider.notifier)
          .set(ThemeMode.values.byName(q['m']!));
      await wait(400);
    case '/tier':
      container
          .read(glassEffectProvider.notifier)
          .set(GlassTier.values.byName(q['t']!));
    case '/reduced':
      reduced.value = q['v'] == '1';
    case '/slow':
      timeDilation = double.parse(q['v']!);
    case '/go':
      GoRouter.of(all((e) => e.widget is Scaffold).first).go(q['p']!);
      await wait(400);
    case '/push':
      unawaited(
        GoRouter.of(all((e) => e.widget is Scaffold).first).push(q['p']!),
      );
    case '/click':
      click(_where(q), right: q['right'] == '1', touch: q['touch'] == '1');
    case '/hover':
      hover(_where(q));
    case '/pop':
      Navigator.of(all((e) => e.widget is Overlay).last).maybePop();
    case '/toast':
      container
          .read(toastProvider.notifier)
          .show(
            q['action'] == null
                ? const ToastMessage('已複製連結', icon: FmpIcons.check)
                : ToastMessage(
                    '這首歌播不了，已經跳到下一首',
                    icon: FmpIcons.warn,
                    action: ToastAction(q['action']!, () {}),
                  ),
          );
    case '/board':
      // 整頁鋪滿一張封面，浮層就壓在它上面：量最壞的情況與前後對照用。
      final state = Navigator.of(navigator.findBoard(), rootNavigator: true)
        ..popUntil((route) => route.isFirst);
      unawaited(
        state.push(
          PageRouteBuilder<void>(
            transitionDuration: Duration.zero,
            pageBuilder: (_, _, _) => Board(picture: q['c']!),
          ),
        ),
      );
      await wait(300);
    case '/menu':
      final context = all((e) => e.widget is Board).first;
      final at = Offset(
        double.parse(q['x'] ?? '60'),
        double.parse(q['y'] ?? '40'),
      );
      if (q['kind'] == 'clear') {
        unawaited(
          showGlassMenu<bool>(
            context: context,
            at: at,
            entries: [
              GlassMenuItem(
                value: true,
                label: t.queue.clear,
                icon: FmpIcons.trash,
                destructive: true,
              ),
            ],
          ),
        );
      } else {
        unawaited(
          showGlassMenu<TrackAction>(
            context: context,
            at: at,
            header: TrackSummary(track: tracks[1], touch: false),
            entries: [
              GlassMenuItem(
                value: TrackAction.play,
                label: t.search.actions.play,
                icon: FmpIcons.play,
                shortcut: '↩',
              ),
              GlassMenuItem(
                value: TrackAction.playNext,
                label: t.queue.actions.playNext,
                icon: FmpIcons.nextUp,
              ),
              const GlassMenuDivider(),
              GlassMenuItem(
                value: TrackAction.removeFromQueue,
                label: t.queue.remove,
                icon: FmpIcons.close,
                shortcut: 'Delete',
                destructive: true,
              ),
            ],
          ),
        );
      }
    case '/confirm':
      final s = t.queue.clearConfirm;
      unawaited(
        showConfirmDialog(
          all((e) => e.widget is Board).first,
          title: s.title,
          message: s.message(count: 24),
          cancelLabel: s.cancel,
          confirmLabel: s.confirm,
          destructive: true,
        ),
      );
    case '/bench':
      return bench(int.parse(q['n'] ?? '12'));
    default:
      return 'unknown ${uri.path}';
  }
  await settle();
  return 'ok';
}

extension on Element {
  /// 最外層 [Navigator] 底下的一個 context。
  BuildContext findBoard() => all((e) => e.widget is Overlay).first;
}

/// 開關選單 [n] 次（在畫面中央按右鍵，再點外面），記每一格的時間。
Future<String> bench(int n) async {
  final timings = <FrameTiming>[];
  void collect(List<FrameTiming> t) => timings.addAll(t);
  final size = MediaQuery.sizeOf(all((e) => e.widget is Overlay).first);
  final row = texts().firstWhere((t) => t.text.contains('示範歌曲 2')).rect.center;
  Future<void> once() async {
    click(row, right: true);
    await wait(500);
    click(Offset(size.width / 2, 12));
    await wait(500);
  }

  await once();
  await once();
  SchedulerBinding.instance.addTimingsCallback(collect);
  for (var i = 0; i < n; i++) {
    await once();
  }
  await wait(300);
  SchedulerBinding.instance.removeTimingsCallback(collect);
  Map<String, Object> stats(Duration Function(FrameTiming t) of) {
    final v = [for (final t in timings) of(t).inMicroseconds / 1000]..sort();
    double at(double f) => v[(f * (v.length - 1)).round()];
    return {
      'p50': at(.5),
      'p90': at(.9),
      'p99': at(.99),
      'max': v.last,
      'over_6.25': v.where((x) => x > 6.25).length,
      'over_16.7': v.where((x) => x > 16.7).length,
    };
  }

  return jsonEncode({
    'opened': n,
    'frames': timings.length,
    'build_ms': stats((t) => t.buildDuration),
    'raster_ms': stats((t) => t.rasterDuration),
  });
}

Future<void> demo(String set) async {
  container
    ..read(chartsProvider)
    ..read(queueProvider)
    ..read(playbackProvider);
  final manifest = (await container.read(pluginHostProvider.future)).plugins
      .firstWhere(
        (p) => p.manifest.capabilities.contains(PluginCapability.charts),
      )
      .manifest;
  tracks = [
    for (var i = 0; i < 24; i++)
      Track(
        ref: TrackRef(pluginId: manifest.id, trackId: '$set$i'),
        title: i.isEven
            ? '示範歌曲 ${i + 1}'
            : '示範歌曲 ${i + 1}：很長的測試曲名 with English title',
        author: '示範作者',
        duration: Duration(seconds: 180 + i * 37),
        coverUrl: 'http://127.0.0.1:$port/cover/$set/$i',
        coverLargeUrl: 'http://127.0.0.1:$port/cover/$set/$i/large',
        url: 'https://example.com/$i',
      ),
  ];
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
  queue.show(Queue.empty.add(tracks).jumpTo(0));
  playback.set(
    PlaybackState(
      track: tracks.first,
      status: PlaybackStatus.paused,
      position: const Duration(minutes: 1, seconds: 36),
      duration: const Duration(minutes: 3),
    ),
  );
  await wait(800);
}

class Board extends StatelessWidget {
  const Board({super.key, required this.picture});

  final String picture;

  @override
  Widget build(BuildContext context) => Material(
    child: Stack(
      children: [
        Positioned.fill(
          child: Image.memory(
            pictures[picture]!,
            fit: BoxFit.cover,
            gaplessPlayback: true,
          ),
        ),
        const Positioned.fill(
          child: ToastLayer(bottom: 24, stretch: false, touch: false),
        ),
      ],
    ),
  );
}

Future<Uint8List> _png(void Function(Canvas canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final image = await recorder.endRecording().toImage(400, 400);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

Future<Uint8List> _solid(Color color) =>
    _png((canvas) => canvas.drawColor(color, BlendMode.src));

/// 畫出來的封面：底色、一個大圓、一個小圓。
Future<Uint8List> _cover(int i) => _png((canvas) {
  const palettes = [
    [0xFF1B1F3B, 0xFFF25F5C, 0xFFFFE066],
    [0xFF0B3D2E, 0xFF7BD389, 0xFFF2F7F2],
    [0xFFFFD6E0, 0xFF6D28D9, 0xFF1E1B4B],
    [0xFFF4A261, 0xFF264653, 0xFFE9C46A],
    [0xFF3A0CA3, 0xFFF72585, 0xFF4CC9F0],
    [0xFFF1FAEE, 0xFF457B9D, 0xFF1D3557],
    [0xFF0F172A, 0xFF38BDF8, 0xFFF0ABFC],
    [0xFFFAF3DD, 0xFF2A9D8F, 0xFFE76F51],
  ];
  final colors = palettes[i];
  canvas
    ..drawColor(Color(colors[0]), BlendMode.src)
    ..drawCircle(const Offset(168, 176), 144, Paint()..color = Color(colors[1]))
    ..drawCircle(const Offset(288, 296), 48, Paint()..color = Color(colors[2]));
});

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
