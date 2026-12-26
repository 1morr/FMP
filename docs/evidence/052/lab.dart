// 票 052 的入口：真的外殼與頁面，資料是假的；用 http 指令操作，不碰游標。改自 050/lab.dart。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/language.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/search/search.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/search/search_query.dart';
import 'package:fmp/ui/toast/toast.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const covers = 'http://127.0.0.1:48052';
final charts = FakeCharts();
final playback = FakePlayback();
final queue = FakeQueue();
final search = FakeSearch();
final virtual = ValueNotifier<Size?>(null);
final reduced = ValueNotifier(false);
final errors = <String>[];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  WidgetsApp.debugAllowBannerOverride = false;
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
errors.add('${DateTime.now().toString().substring(14, 22)} ${d.exceptionAsString().split('\n').first} ${RegExp(r'[a-z_]+\.dart:\d+:\d+').allMatches(d.toString()).map((m) => m[0]).take(2).join(' ')}');
    old?.call(d);
  };
  final dir = Directory.systemTemp.createTempSync('fmp_t052_');
  final log = await Log.open(dir, minimumLevel: LogLevel.info);
  final host = PluginHost(bundles: await loadBundledPlugins(rootBundle), log: log);
  runApp(
    ListenableBuilder(
      listenable: Listenable.merge([virtual, reduced]),
      builder: (context, child) {
        final size = virtual.value;
        final media = MediaQuery.of(context);
        final s = size ?? media.size;
        return Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: s,
            child: SizedBox(
              child: MediaQuery(
                data: media.copyWith(
                  size: s,
                  disableAnimations: reduced.value,
                  viewPadding: phoneInsets ?? media.viewPadding,
                  padding: phoneInsets ?? media.padding,
                ),
                child: child!,
              ),
            ),
          ),
        );
      },
      child: buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          pluginHostProvider.overrideWith((_) => host),
          chartsProvider.overrideWith(() => charts),
          playbackProvider.overrideWith(() => playback),
          queueProvider.overrideWith(() => queue),
          searchProvider.overrideWith(() => search),
          coverImageLoaderProvider.overrideWithValue(NetworkImage.new),
        ],
      ),
    ),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, const int.fromEnvironment('LAB_PORT', defaultValue: 48053));
  unawaited(() async {
    await for (final request in server) {
      String body;
      try {
        body = await command(request.uri).timeout(const Duration(seconds: 12));
      } catch (e, s) {
        body = 'ERROR $e\n${s.toString().split('\n').take(8).join('\n')}';
      }
      request.response.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
      request.response.write('$body\n');
      await request.response.close();
    }
  }());
}

EdgeInsets? phoneInsets;

Iterable<Element> all(bool Function(Element e) test) sync* {
  final stack = <Element>[WidgetsBinding.instance.rootElement!];
  while (stack.isNotEmpty) {
    final e = stack.removeLast();
    if (test(e)) yield e;
    final kids = <Element>[];
    e.debugVisitOnstageChildren(kids.add);
    stack.addAll(kids.reversed);
  }
}

ProviderContainer get container =>
    ProviderScope.containerOf(all((e) => e.widget is Navigator).first);

Rect rectOf(Element e) {
  final box = e.renderObject! as RenderBox;
  return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
}

int pointer = 100;
Offset mouseAt = const Offset(-1, -1);
bool mouseAdded = false;

void send(PointerEvent e) => GestureBinding.instance.handlePointerEvent(e);

void hover(Offset at) {
  if (!mouseAdded) {
    send(const PointerAddedEvent(kind: PointerDeviceKind.mouse, device: 77));
    mouseAdded = true;
  }
  send(PointerHoverEvent(kind: PointerDeviceKind.mouse, device: 77, position: at, delta: at - mouseAt));
  mouseAt = at;
}

int hold = 40;
Future<void> tap(Offset at, {bool right = false, bool touch = false}) async {
  final id = pointer++;
  final kind = touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse;
  final device = touch ? 78 : 77;
  if (!touch) hover(at);
  send(PointerDownEvent(pointer: id, kind: kind, device: device, position: at, buttons: right ? kSecondaryButton : kPrimaryButton));
  await Future<void>.delayed(Duration(milliseconds: hold));
  send(PointerUpEvent(pointer: id, kind: kind, device: device, position: at));
}

/// key= / text= / type= / tip= / label=，n 是第幾個。
Element find(Map<String, String> q) {
  bool match(Element e) {
    final w = e.widget;
    if (q['key'] case final k?) return w.key.toString().contains(k);
    if (q['text'] case final t?) {
      return e.renderObject is RenderParagraph &&
          w is RichText && w.text.toPlainText() == t;
    }
    if (q['type'] case final t?) return w.runtimeType.toString() == t;
    if (q['tip'] case final t?) return w is Tooltip && w.message == t;
    if (q['label'] case final t?) return w is Semantics && w.properties.label == t;
    return false;
  }

  return all(match).elementAt(int.parse(q['n'] ?? '0'));
}

PluginManifest? manifest;

const titles = [
  ('末班車', '灰階合唱團'),
  ('【現場】深夜最後一首歌，全場一起唱到天亮的完整版 4K 收藏', '示範頻道'),
  ('夜の環状線 / Loop Line at Night (Official Audio)', '灯台もと'),
  ('【翻唱】雨棚下的四十五分鐘：很長很長的標題要折成兩行才放得下，再長就要截斷', '微光郵局'),
  ('海邊的信箱 (Demo)', '微光郵局'),
  ('December Will Shine', '示範作者'),
  ('Rooftop Session 冬', '夜航電台'),
  ('鋼琴版 晚安', '示範作者'),
];

String? url(String name) => name == '-' ? null : '$covers/$name.png';

Future<String> command(Uri uri) async {
  final q = uri.queryParameters;
  switch (uri.path) {
    case '/demo':
      manifest ??= (await container.read(pluginHostProvider.future)).plugins.first.manifest;
      final names = q['covers']!.split(',');
      final tracks = [
        for (final (i, n) in names.indexed)
          Track(
            ref: TrackRef(pluginId: manifest!.id, trackId: 'demo$i'),
            title: i == 0 && q['title'] != null ? q['title']! : titles[i % titles.length].$1,
            author: titles[i % titles.length].$2,
            duration: Duration(seconds: 180 + i * 37),
            coverUrl: url(n),
            coverLargeUrl: url(n),
            url: 'https://example.com/$i',
          ),
      ];
      charts.show(
        ChartsState(
          sources: [
            for (var s = 0; s < int.parse(q['sources'] ?? '1'); s++)
              SourceChart(
                manifest: manifest!,
                chart: Chart(tracks: tracks.take(10).toList(), fetchedAt: DateTime.now()),
              ),
          ],
        ),
      );
      queue.show(Queue.empty.add(tracks).jumpTo(int.parse(q['playing'] ?? '0')).withRepeat(Repeat.all));
      container.read(searchProvider);
      container.read(searchQueryProvider).text = q['q'] ?? '示範';
      container.read(playbackProvider);
      search.show(
        SearchState(
          query: '示範',
          sources: [SourceResults(manifest: manifest!, pages: [tracks], isEnd: true)],
        ),
      );
      if (q['playing'] == 'none') {
        playback.set(null);
      } else {
        final i = int.parse(q['playing'] ?? '0');
        playback.set(
          PlaybackState(
            track: tracks[i],
            status: PlaybackStatus.playing,
            position: const Duration(minutes: 1, seconds: 36),
            duration: const Duration(minutes: 4, seconds: 12),
          ),
        );
      }
    case '/play':
      // 換成佇列裡的第幾首。
      final i = int.parse(q['i']!);
      queue.show(container.read(queueProvider).jumpTo(i));
      playback.set(PlaybackState(track: container.read(queueProvider).current!.track, status: PlaybackStatus.playing, position: const Duration(minutes: 1, seconds: 36), duration: const Duration(minutes: 4, seconds: 12)));
    case '/slow':
      timeDilation = double.parse(q['x']!);
    case '/reduced':
      reduced.value = q['on'] == '1';
    case '/theme':
      container.read(themeModeProvider.notifier).set(ThemeMode.values.byName(q['m']!));
    case '/tier':
      container.read(glassEffectProvider.notifier).set(GlassTier.values.byName(q['t']!));
    case '/lang':
      container.read(languageProvider.notifier).set(AppLocale.values.byName(q['l']!));
    case '/go':
      GoRouter.of(all((e) => e.widget is Navigator).last).go(q['p']!);
    case '/push':
      unawaited(GoRouter.of(all((e) => e.widget is Navigator).last).push(q['p']!));
    case '/back':
      GoRouter.of(all((e) => e.widget is Navigator).last).pop();
    case '/size':
      if (q['w'] case final w?) {
        virtual.value = Size(double.parse(w), double.parse(q['h']!));
      } else if (q['real'] == '1') {
        virtual.value = null;
      }
      final view = PlatformDispatcher.instance.views.first;
      return 'window ${view.physicalSize / view.devicePixelRatio} virtual ${virtual.value}';
    case '/platform':
      debugDefaultTargetPlatformOverride = q['p'] == 'ios' ? TargetPlatform.iOS : null;
      phoneInsets = q['p'] == 'ios' ? const EdgeInsets.only(top: 47, bottom: 34) : null;
      await WidgetsBinding.instance.reassembleApplication();
    case '/scroll':
      final axis = q['axis'] == 'x' ? Axis.horizontal : Axis.vertical;
      final out = <String>[];
      for (final e in all((e) => e is StatefulElement && e.state is ScrollableState)) {
        final s = (e as StatefulElement).state as ScrollableState;
        if (axisDirectionToAxis(s.axisDirection) != axis || !s.position.hasContentDimensions) continue;
        if (s.position.maxScrollExtent <= 0) continue;
        if (q['v'] case final v?) {
          s.position.jumpTo((v == 'max' ? 1e9 : double.parse(v)).clamp(0.0, s.position.maxScrollExtent));
        }
        out.add('${s.position.pixels.toStringAsFixed(0)}/${s.position.maxScrollExtent.toStringAsFixed(0)} ${rectOf(e)}');
      }
      return out.join('\n');
    case '/tap':
      final e = find(q);
      final at = rectOf(e).center;
      await tap(at, right: q['right'] == '1', touch: q['touch'] == '1');
      return 'tapped ${e.widget.runtimeType} at $at';
    case '/tapat':
      await tap(Offset(double.parse(q['x']!), double.parse(q['y']!)), right: q['right'] == '1', touch: q['touch'] == '1');
    case '/hover':
      hover(q['x'] == null ? rectOf(find(q)).center : Offset(double.parse(q['x']!), double.parse(q['y']!)));
    case '/rect':
      final r = rectOf(find(q));
      return '${r.left.round()},${r.top.round()} ${r.width.round()}×${r.height.round()}（底 ${r.bottom.round()}）';
    case '/toast':
      container.read(toastProvider.notifier).show(
        ToastMessage('示範提示：這首播不了，因為連不上網路', action: ToastAction('重試', () {})),
      );
    case '/key':
      final (p, l) = switch (q['k']) {
        'tab' => (PhysicalKeyboardKey.tab, LogicalKeyboardKey.tab),
        'enter' => (PhysicalKeyboardKey.enter, LogicalKeyboardKey.enter),
        'esc' => (PhysicalKeyboardKey.escape, LogicalKeyboardKey.escape),
        'space' => (PhysicalKeyboardKey.space, LogicalKeyboardKey.space),
        'right' => (PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight),
        'down' => (PhysicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowDown),
        'f10' => (PhysicalKeyboardKey.f10, LogicalKeyboardKey.f10),
        _ => throw ArgumentError(),
      };
      void put(KeyEvent e) {
        HardwareKeyboard.instance.handleKeyEvent(e);
        // ignore: deprecated_member_use
        ServicesBinding.instance.keyEventManager.keyMessageHandler!(KeyMessage([e], null));
      }
      final shift = q['shift'] == '1';
      if (shift) put(const KeyDownEvent(physicalKey: PhysicalKeyboardKey.shiftLeft, logicalKey: LogicalKeyboardKey.shiftLeft, timeStamp: Duration.zero));
      put(KeyDownEvent(physicalKey: p, logicalKey: l, timeStamp: Duration.zero));
      put(KeyUpEvent(physicalKey: p, logicalKey: l, timeStamp: Duration.zero));
      if (shift) put(const KeyUpEvent(physicalKey: PhysicalKeyboardKey.shiftLeft, logicalKey: LogicalKeyboardKey.shiftLeft, timeStamp: Duration.zero));
    case '/focus':
      // 焦點在哪、畫面上看得到的外框在哪、裡面第一段字；不打開輔助功能。
      final f = FocusManager.instance.primaryFocus;
      if (f?.context == null) return 'none';
      String textIn(Element e) {
        String? out;
        void visit(Element c) {
          if (out != null) return;
          if (c.widget case final RichText r when r.text.toPlainText().trim().isNotEmpty) out = r.text.toPlainText();
          if (c.widget case final Tooltip t) out ??= t.message;
          c.debugVisitOnstageChildren(visit);
        }
        visit(e);
        if (out == null) e.visitAncestorElements((c) { if (c.widget case final Tooltip t) { out = t.message; } return out == null && c.widget is! Overlay; });
        return out ?? '?';
      }
      String r(Rect x) => '${x.left.round()},${x.top.round()} ${x.width.round()}x${x.height.round()}';
      final rings = all((e) => e.widget.runtimeType.toString() == 'FocusRing' && (e.widget as dynamic).visible == true).toList();
      return '${f!.debugLabel ?? f.context!.widget.runtimeType} ring=${rings.map((e) => '${r(rectOf(e))} "${textIn(e)}"').toList()}';
    case '/ink':
      // 玻璃裡每段字的顏色，與玻璃目前的填色。
      final out = <String>[];
      for (final g in all((e) => e.widget is Glass)) {
        final w = g.widget as Glass;
        final texts = <String>[];
        String? fill;
        void visit(Element e) {
          if (e.widget case final RichText r) {
            Color? c;
            r.text.visitChildren((s) { c ??= s.style?.color; return c == null; });
            texts.add('"${r.text.toPlainText()}" ${hex(c)}');
          }
          e.debugVisitOnstageChildren(visit);
        }
        g.debugVisitOnstageChildren(visit);
        out.add('${w.variant.name} ${rectOf(g)} ${fill ?? ''} ${texts.join('; ')}');
      }
      return out.join('\n');
    case '/texts':
      return all((e) => e.widget is RichText).map((e) => (e.widget as RichText).text.toPlainText()).join(' | ');
    case '/errors':
      final out = errors.join('\n----\n');
      errors.clear();
      return out.isEmpty ? 'none' : out;
    case '/frames':
      // 靜止時一秒出幾幀。
      var n = 0;
      void count(List<FrameTiming> t) => n += t.length;
      SchedulerBinding.instance.addTimingsCallback(count);
      await Future<void>.delayed(const Duration(seconds: 4));
      SchedulerBinding.instance.removeTimingsCallback(count);
      return '$n frames in 4 s';
    case '/frame':
      SchedulerBinding.instance.scheduleFrame();
      await SchedulerBinding.instance.endOfFrame.timeout(const Duration(seconds: 3));
      return 'ok';
    default:
      return 'unknown ${uri.path}';
  }
  await Future<void>.delayed(const Duration(milliseconds: 50));
  return 'ok';
}

String hex(Color? c) => c == null ? '-' : '#${c.toARGB32().toRadixString(16).padLeft(8, '0')}';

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
  void set(PlaybackState? value) => state = value;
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

class FakeSearch extends Search {
  @override
  SearchState? build() => null;
  void show(SearchState value) => state = value;
  @override
  Future<void> search(String query) async {}
}
