// 票 063 的試驗入口（macOS）：照 main 組起來的真 App（真的資料庫、播放器、插件），
// 只有網路是假的 B 站，音訊無聲；不接系統媒體控制，不蓋掉別的 App 的。視窗幾乎
// 透明、不搶前景，用 http://127.0.0.1:47994/<指令> 操作。怎麼跑見 README.md。
//
// 環境變數：KEEP=1 接著上一次的資料開（重開 App）；OLD_DB 是 gzip 再 base64 的
// 資料庫，先放好再開（升級）；SHELF=1 首頁換成一排封面架（榜上的歌）的試驗頁。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderBox, ScrollCacheExtent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:fmp/app/app.dart';
import 'package:fmp/app/audio_backend_lifecycle.dart';
import 'package:fmp/app/i18n/language.dart';
import 'package:fmp/app/i18n/plural_rules.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/router.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/app/storage_notice.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/platform/cover_image.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/log_directory.dart';
import 'package:fmp/platform/traffic_lights.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/search/search_history.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/shell/app_shell.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/integration_test/real_run/fake_bilibili.dart';
import '../../../app/test/support/scratch_data.dart';
import '../076/menu_lab.dart' as lab;

const _port = 47994;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  HttpOverrides.global = await FakeBilibili.start();
  await useScratchData(
    fresh: env['KEEP'] != '1',
    howToRun: 'see docs/evidence/063/README.md',
  );
  final data = await appDataDirectory();
  keepCoverCacheIn(data);
  final file = await databaseFile(data);
  if (env['OLD_DB'] case final old?) {
    file.writeAsBytesSync(gzip.decode(base64Decode(old)));
  }
  final log = await Log.open(logDirectory(data), minimumLevel: LogLevel.info);
  final storage = await openStorage(file, log);
  LanguageSetting.applySaved(storage.settings);
  LocaleSettings.setLocaleSync(AppLocale.zhTw);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
  final overrides = [
    logProvider.overrideWithValue(log),
    appDatabaseProvider.overrideWithValue(storage.database),
    savedQueueProvider.overrideWithValue(storage.saved),
    savedSettingsProvider.overrideWithValue(storage.settings),
    savedPlayHistoryProvider.overrideWithValue(storage.recent),
    storageNoticeProvider.overrideWithValue(storage.notice),
    audioBackendOverride(() => createAudioBackend(log)),
  ];
  runApp(
    env['SHELF'] == '1'
        ? _shelfApp(overrides)
        : buildRoot(overrides: overrides),
  );
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  lab.window.floatUnseen();
  _resume();
  await for (final request in server) {
    unawaited(() async {
      try {
        // 視窗在背景，改大小時系統會再說一次「不在前景」，焦點就停了。
        _resume();
        final reply = await _command(request.uri, lab.container);
        reply is Uint8List
            ? request.response.add(reply)
            : request.response.add(utf8.encode('$reply'));
      } on Object catch (e, s) {
        request.response.add(utf8.encode('ERROR $e\n$s'));
      }
      await request.response.close();
    }());
  }
}

void _resume() {
  if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    WidgetsBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
  }
}

Future<Object> _command(Uri uri, ProviderContainer c) async {
  final q = uri.queryParameters;
  final queue = c.read(queueProvider.notifier);
  final playback = c.read(playbackProvider.notifier);
  switch (uri.path) {
    case '/state':
      final s = c.read(playbackProvider);
      final saved = c.read(queueProvider);
      return jsonEncode({
        'pid': pid,
        'track': s?.track.ref.trackId,
        'status': s?.status.name,
        'position': s?.position.inSeconds,
        'temporary': c.read(temporaryPlayProvider)?.track.ref.trackId,
        'queue': [for (final e in saved.entries) e.track.ref.trackId],
        'current': saved.currentIndex,
        'repeat': saved.repeat.name,
        'recent': [for (final t in c.read(playHistoryProvider)) t.ref.trackId],
        'searches': (await c.read(searchHistoryProvider.future)).length,
        'theme': c.read(themeModeProvider).name,
        'glassSide': c.read(sideSeeThroughProvider),
        'notice': c.read(storageNoticeProvider)?.name,
      });
    case '/rows':
      // 資料庫裡的每一筆，舊到新。
      await c.read(playHistoryProvider.notifier).idle;
      final db = c.read(appDatabaseProvider)!;
      return jsonEncode([
        for (final row in await db.select(db.playHistoryEntries).get())
          row.trackId,
      ]);
    case '/queue':
      // 榜上的前 n 首排進佇列。
      await queue.add(
        c
            .read(chartsProvider)
            .sources
            .firstWhere((s) => s.manifest.id == 'bilibili')
            .chart!
            .tracks
            .take(int.parse(q['n']!))
            .toList(),
      );
    case '/ring':
      return jsonEncode([
        for (final e in lab.all(
          (e) => e.widget is FocusRing && (e.widget as FocusRing).visible,
        ))
          if (e.renderObject case final RenderBox box)
            [
              box.localToGlobal(Offset.zero).dx,
              box.localToGlobal(Offset.zero).dy,
              box.size.width,
              box.size.height,
            ],
      ]);
    case '/netease':
      // 假的榜上沒有能播的，從真插件的搜尋拿第 i 首來臨時播放。
      final host = await c.read(pluginHostProvider.future);
      final found = await host.plugins
          .firstWhere((p) => p.manifest.id == 'netease')
          .search('x');
      await queue.playTemporarily(found.tracks[int.parse(q['i']!)]);
    case '/pause':
      await playback.pause();
    case '/end':
      await playback.seek(
        c.read(playbackProvider)!.duration! - const Duration(seconds: 1),
      );
    case '/repeat':
      queue.cycleRepeat();
    case '/go':
      GoRouter.of(lab.all((e) => e.widget is AppShell).first).go(q['p']!);
      await lab.wait(500);
    case '/shot':
      return lab.shot();
    case '/texts':
      return jsonEncode([
        for (final t in lab.texts())
          [t.text, t.rect.left, t.rect.top, t.rect.right, t.rect.bottom],
      ]);
    case '/size':
      lab.window.resize(0, double.parse(q['w']!), double.parse(q['h']!));
      await lab.wait(500);
    case '/theme':
      await c
          .read(themeModeProvider.notifier)
          .set(ThemeMode.values.byName(q['m']!));
      await lab.wait(500);
    case '/slow':
      timeDilation = double.parse(q['v']!);
      return 'ok';
    case '/scroll':
      Scrollable.of(
        lab.all((e) => e.widget is SectionTitle).first,
        axis: Axis.vertical,
      ).position.jumpTo(double.parse(q['to']!));
    case '/key':
      _press(switch (q['k']) {
        'tab' => LogicalKeyboardKey.tab,
        _ => LogicalKeyboardKey.arrowDown,
      });
      await lab.wait(300);
    case '/click':
      lab.click(_at(q), right: q['right'] == '1');
    case '/meta':
      // 按住或放開 ⌘。
      final at = Duration(milliseconds: DateTime.now().millisecondsSinceEpoch);
      const physical = PhysicalKeyboardKey.metaLeft;
      const logical = LogicalKeyboardKey.metaLeft;
      HardwareKeyboard.instance.handleKeyEvent(
        q['down'] == '1'
            ? KeyDownEvent(
                physicalKey: physical,
                logicalKey: logical,
                timeStamp: at,
              )
            : KeyUpEvent(
                physicalKey: physical,
                logicalKey: logical,
                timeStamp: at,
              ),
      );
    case '/hover':
      lab.hover(_at(q));
    case '/drag' || '/swipe':
      await _drag(_at(q), double.parse(q['dx']!), pad: uri.path == '/swipe');
    default:
      return 'unknown';
  }
  await lab.settle();
  return 'ok';
}

/// 走和真的鍵盤一樣的路（全域的處理，再來是焦點）。
void _press(LogicalKeyboardKey key) {
  final physical = PhysicalKeyboardKey(key.keyId);
  final at = Duration(milliseconds: DateTime.now().millisecondsSinceEpoch);
  for (final event in [
    KeyDownEvent(physicalKey: physical, logicalKey: key, timeStamp: at),
    KeyUpEvent(physicalKey: physical, logicalKey: key, timeStamp: at),
  ]) {
    if (HardwareKeyboard.instance.handleKeyEvent(event)) continue;
    // ignore: deprecated_member_use -- 測試綁定以外送按鍵只有這條路。
    ServicesBinding.instance.keyEventManager.keyMessageHandler?.call(
      // ignore: deprecated_member_use
      KeyMessage([event], null),
    );
  }
}

Offset _at(Map<String, String> q) =>
    Offset(double.parse(q['x']!), double.parse(q['y']!));

/// 按住橫拖 [dx]；[pad] 時是觸控板兩指橫掃。
Future<void> _drag(Offset at, double dx, {required bool pad}) async {
  const pointer = 700;
  const steps = 12;
  final view = WidgetsBinding.instance.platformDispatcher.views.first.viewId;
  Duration now() => SchedulerBinding.instance.currentSystemFrameTimeStamp;
  void send(PointerEvent e) => GestureBinding.instance.handlePointerEvent(e);
  final step = Offset(dx / steps, 0);
  send(
    pad
        ? PointerPanZoomStartEvent(
            viewId: view,
            pointer: pointer,
            position: at,
            timeStamp: now(),
          )
        : PointerDownEvent(
            viewId: view,
            pointer: pointer,
            position: at,
            kind: PointerDeviceKind.mouse,
            timeStamp: now(),
          ),
  );
  for (var i = 1; i <= steps; i++) {
    await lab.wait(16);
    send(
      pad
          ? PointerPanZoomUpdateEvent(
              viewId: view,
              pointer: pointer,
              position: at,
              pan: step * i.toDouble(),
              panDelta: step,
              timeStamp: now(),
            )
          : PointerMoveEvent(
              viewId: view,
              pointer: pointer,
              position: at + step * i.toDouble(),
              delta: step,
              kind: PointerDeviceKind.mouse,
              timeStamp: now(),
            ),
    );
  }
  await lab.wait(120);
  send(
    pad
        ? PointerPanZoomEndEvent(
            viewId: view,
            pointer: pointer,
            position: at,
            timeStamp: now(),
          )
        : PointerUpEvent(
            viewId: view,
            pointer: pointer,
            position: at + Offset(dx, 0),
            kind: PointerDeviceKind.mouse,
            timeStamp: now(),
          ),
  );
}

/// 真的外殼，首頁換成 [_ShelfPage]。
Widget _shelfApp(List<Override> overrides) {
  configurePluralRules();
  final router = GoRouter(
    initialLocation: Destination.home.path,
    routes: [
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: Destination.home.path,
            builder: (_, _) => const _ShelfPage(),
          ),
        ],
      ),
    ],
  );
  return ProviderScope(
    retry: noRetry,
    overrides: overrides,
    child: ExitGuard(
      child: TrafficLights(
        child: TranslationProvider(
          child: Consumer(
            builder: (context, ref, _) => MaterialApp.router(
              routerConfig: router,
              themeMode: ref.watch(themeModeProvider),
              theme: buildTheme(
                brightness: Brightness.light,
                density: Density.ofWindow(MediaQuery.sizeOf(context).width),
              ),
              darkTheme: buildTheme(
                brightness: Brightness.dark,
                density: Density.ofWindow(MediaQuery.sizeOf(context).width),
              ),
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              supportedLocales: AppLocaleUtils.supportedLocales,
              locale: TranslationProvider.of(context).flutterLocale,
            ),
          ),
        ),
      ),
    ),
  );
}

class _ShelfPage extends ConsumerStatefulWidget {
  const _ShelfPage();

  @override
  ConsumerState<_ShelfPage> createState() => _ShelfPageState();
}

class _ShelfPageState extends ConsumerState<_ShelfPage> {
  @override
  void initState() {
    super.initState();
    unawaited(ref.read(chartsProvider.notifier).refreshStale());
  }

  @override
  Widget build(BuildContext context) {
    final insets = ShellInsets.of(context);
    final tracks =
        ref.watch(chartsProvider).sources.firstOrNull?.chart?.tracks ??
        const [];
    return ListView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
      padding: EdgeInsets.only(top: insets.top, bottom: insets.bottom),
      children: [
        CoverShelf(
          title: '試驗頁：榜上的歌',
          insets: EdgeInsets.only(left: insets.left, right: insets.right),
          count: tracks.length,
          itemBuilder: (_, i, size) => CoverCard.track(tracks[i], size: size),
        ),
        const SizedBox(height: 2400),
      ],
    );
  }
}
