// 審查用入口：真的外殼與頁面，資料是假的；用 http 指令操作，不碰游標。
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

const covers = 'http://127.0.0.1:48050';
final charts = FakeCharts();
final playback = FakePlayback();
final queue = FakeQueue();
final search = FakeSearch();
final virtual = ValueNotifier<Size?>(null);
final errors = <String>[];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  WidgetsApp.debugAllowBannerOverride = false;
  final old = FlutterError.onError;
  FlutterError.onError = (d) {
errors.add('${DateTime.now().toString().substring(14, 22)} ${d.exceptionAsString().split('\n').first} ${RegExp(r'[a-z_]+\.dart:\d+:\d+').allMatches(d.toString()).map((m) => m[0]).take(2).join(' ')}');
    old?.call(d);
  };
  final dir = Directory.systemTemp.createTempSync('fmp_t050_');
  final log = await Log.open(dir, minimumLevel: LogLevel.info);
  final host = PluginHost(bundles: await loadBundledPlugins(rootBundle), log: log);
  runApp(
    ValueListenableBuilder(
      valueListenable: virtual,
      builder: (context, size, child) {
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
                  viewPadding: phoneInsets,
                  padding: phoneInsets,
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
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, const int.fromEnvironment('LAB_PORT', defaultValue: 48051));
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

EdgeInsets phoneInsets = EdgeInsets.zero;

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

String? url(String name) => name == '-' ? null : '$covers/$name.jpg';

Future<String> command(Uri uri) async {
  final q = uri.queryParameters;
  switch (uri.path) {
    case '/demo':
      manifest ??= (await container.read(pluginHostProvider.future)).plugins.first.manifest;
      final names = q['covers']!.split(',');
      final long = q['long'] == '1';
      final tracks = [
        for (final (i, n) in names.indexed)
          Track(
            ref: TrackRef(pluginId: manifest!.id, trackId: 'demo$i'),
            title: long || i % 3 == 1 ? '示範歌曲 ${i + 1}：很長很長的標題要折成兩行才放得下，再長就要截斷' : '示範歌曲 ${i + 1}',
            author: long ? '名字也很長很長很長很長的示範作者' : '示範作者',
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
      queue.show(Queue.empty.add(tracks).jumpTo(0));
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
    case '/charts':
      
      charts.show(switch (q['s']) {
        'starting' => const ChartsState(starting: true),
        'loading' => ChartsState(sources: [SourceChart(manifest: manifest!, loading: true)]),
        'failed' => ChartsState(sources: [SourceChart(manifest: manifest!, error: const ParseFailure())]),
        'offline' => ChartsState(sources: [SourceChart(manifest: manifest!, error: const NetworkError())]),
        'none' => const ChartsState(),
        _ => throw ArgumentError(),
      });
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
    case '/sweep':
      final h = double.parse(q['h']!);
      final from = double.parse(q['from']!), to = double.parse(q['to']!);
      const n = 60;
      for (var i = 0; i <= n; i++) {
        virtual.value = Size(from + (to - from) * i / n, h);
        await SchedulerBinding.instance.endOfFrame;
      }
    case '/platform':
      debugDefaultTargetPlatformOverride = q['p'] == 'ios' ? TargetPlatform.iOS : null;
      phoneInsets = q['p'] == 'ios' ? const EdgeInsets.only(top: 59, bottom: 34) : EdgeInsets.zero;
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
    case '/hold':
      hold = int.parse(q['ms']!);
    case '/hover':
      hover(q['x'] == null ? rectOf(find(q)).center : Offset(double.parse(q['x']!), double.parse(q['y']!)));
    case '/rect':
      return '${rectOf(find(q))}';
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
    case '/burst':
      // 同一輪裡連續做完，中間不等下一幀：menu、repeat、down、push:<路徑>。
      void put(LogicalKeyboardKey l, PhysicalKeyboardKey p, {bool repeat = false}) {
        void one(KeyEvent e) {
          HardwareKeyboard.instance.handleKeyEvent(e);
          // ignore: deprecated_member_use
          ServicesBinding.instance.keyEventManager.keyMessageHandler!(KeyMessage([e], null));
        }
        one(KeyDownEvent(physicalKey: p, logicalKey: l, timeStamp: Duration.zero));
        for (var i = 0; repeat && i < 3; i++) {
          one(KeyRepeatEvent(physicalKey: p, logicalKey: l, timeStamp: Duration.zero));
        }
        one(KeyUpEvent(physicalKey: p, logicalKey: l, timeStamp: Duration.zero));
      }
      for (final step in q['do']!.split(',')) {
        switch (step) {
          case 'menu':
            put(LogicalKeyboardKey.contextMenu, PhysicalKeyboardKey.contextMenu);
          case 'repeat':
            put(LogicalKeyboardKey.contextMenu, PhysicalKeyboardKey.contextMenu, repeat: true);
          case 'down':
            put(LogicalKeyboardKey.arrowDown, PhysicalKeyboardKey.arrowDown);
          default:
            unawaited(GoRouter.of(all((e) => e.widget is Navigator).last).push(step.substring('push:'.length)));
        }
      }
    case '/menus':
      // 開著幾層選單，第一層的頭一行字。
      final menus = all((e) => e.widget.runtimeType.toString().startsWith('_GlassMenu<')).toList();
      if (menus.isEmpty) return '0';
      final text = all((e) => e.widget is RichText).map((e) => (e.widget as RichText).text.toPlainText());
      return '${menus.length} ${text.where((t) => t.startsWith('示範歌曲')).lastOrNull ?? ''}';
    case '/life':
      for (final x in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        // ignore: invalid_use_of_protected_member
        WidgetsBinding.instance.handleAppLifecycleStateChanged(x);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    case '/wheel':
      send(PointerScrollEvent(kind: PointerDeviceKind.mouse, device: 77, position: Offset(double.parse(q['x']!), double.parse(q['y']!)), scrollDelta: Offset(double.parse(q['dx'] ?? '0'), double.parse(q['dy'] ?? '0'))));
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
    case '/semantics':
      SemanticsBinding.instance.ensureSemantics();
    case '/sem':
      // 語意樹上每個節點：名字、是不是焦點、在螢幕上的框。
      final out = <String>[];
      void walk(SemanticsNode n, Matrix4 parent) {
        final m = parent.clone();
        if (n.transform case final t?) m.multiply(t);
        final d = n.getSemanticsData();
        final r = MatrixUtils.transformRect(m, n.rect);
        final hidden = d.flagsCollection.isHidden;
        if (d.label.isNotEmpty || d.tooltip.isNotEmpty) {
          out.add('${d.label.replaceAll('\n', '/')}|${d.tooltip}${d.flagsCollection.isFocused == ui.Tristate.isTrue ? '|FOCUS' : ''}${hidden ? '|hidden' : ''} ${r.left.round()},${r.top.round()} ${r.width.round()}x${r.height.round()}');
        }
        n.visitChildren((c) { walk(c, m); return true; });
      }
      final root = RendererBinding.instance.renderViews.first.owner!.semanticsOwner?.rootSemanticsNode;
      if (root != null) walk(root, Matrix4.identity());
      return out.join('\n');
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
