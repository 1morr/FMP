// 票 087 的試驗入口（macOS）：照 main 組起來的真 App（真的資料庫、播放器、插件），
// 只有網路是假的 B 站，音訊無聲；不接系統媒體控制，不蓋掉別的 App 的。視窗幾乎
// 透明、不搶前景，用 http://127.0.0.1:47994/<指令> 操作。怎麼跑見 README.md。
//
// 環境變數：KEEP=1 接著上一次的資料開（重開 App）；SIGNED_IN=netease 假裝登入了它，
// 不給就和現在的 App 一樣沒有登入。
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
import 'package:fmp/platform/interface_scale.dart';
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
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/shell/app_shell.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/integration_test/real_run/fake_bilibili.dart';
import '../../../app/integration_test/real_run/fake_netease.dart';
import '../../../app/test/support/scratch_data.dart';
import '../076/menu_lab.dart' as lab;

const _port = 47994;

Future<void> main() async {
  FmpBinding.ensureInitialized();
  final env = Platform.environment;
  FakeNetease.playlistsDown = env['DOWN'] == '1';
  HttpOverrides.global = await FakeBilibili.start();
  await useScratchData(
    fresh: env['KEEP'] != '1',
    howToRun: 'see docs/evidence/087/README.md',
  );
  final data = await appDataDirectory();
  keepCoverCacheIn(data);
  final file = await databaseFile(data);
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
    if (env['SIGNED_IN'] case final source?)
      signedInSourcesProvider.overrideWithValue({source}),
  ];
  runApp(buildRoot(overrides: overrides));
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
  switch (uri.path) {
    case '/state':
      final s = c.read(playbackProvider);
      final saved = c.read(queueProvider);
      return jsonEncode({
        'pid': pid,
        'track': s?.track.title,
        'status': s?.status.name,
        'temporary': c.read(temporaryPlayProvider)?.track.title,
        'queued': saved.entries.length,
        'next': [for (final e in saved.entries.take(6)) e.track.title],
        'current': saved.currentIndex,
        'shuffled': saved.shuffled,
        'source': '${c.read(playingSourceProvider)}',
        'recommended': c.read(recommendationsProvider).interleaved.length,
        'page': lab.all((e) => e.widget is PlaylistView).isNotEmpty,
        'scroll': _scrolls().lastOrNull?.pixels,
        'glassSide': c.read(sideSeeThroughProvider),
        'focus': _focusName(),
        'card': FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<CoverCard>() !=
            null,
        'scale': InterfaceScale.of(lab.all((e) => e.widget is AppShell).first),
      });
    case '/pause':
      await c.read(playbackProvider.notifier).playPause();
    case '/clear':
      await c.read(queueProvider.notifier).clear();
    case '/down':
      FakeNetease.playlistsDown = q['v'] == '1';
    case '/delay':
      FakeNetease.playlistDelay = Duration(milliseconds: int.parse(q['ms']!));
    case '/refresh':
      unawaited(c.read(recommendationsProvider.notifier).refresh());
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
    case '/interface':
      await c
          .read(interfaceSizeProvider.notifier)
          .set(InterfaceSize.values.byName(q['size']!));
      await lab.wait(500);
    case '/slow':
      timeDilation = double.parse(q['v']!);
      return 'ok';
    case '/scroll':
      _scrolls().last.jumpTo(double.parse(q['to']!));
    case '/key':
      _press(switch (q['k']) {
        'tab' => LogicalKeyboardKey.tab,
        'esc' => LogicalKeyboardKey.escape,
        'enter' => LogicalKeyboardKey.enter,
        _ => LogicalKeyboardKey.arrowDown,
      });
      await lab.wait(300);
    case '/click':
      lab.click(_at(q), right: q['right'] == '1');
      if (q['now'] == '1') return 'ok';
    case '/hover':
      lab.hover(_at(q));
    default:
      return 'unknown';
  }
  await lab.settle();
  return 'ok';
}

/// 鍵盤選到的東西的提示文字；沒有是 null。
String? _focusName() {
  String? name;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    if (e.widget case Tooltip(:final message?)) name = message;
    return name == null && e.widget is! PlaylistView;
  });
  return name;
}

/// 看得到的頁面的直向捲動區，最上面那頁在最後。
Iterable<ScrollPosition> _scrolls() => [
  for (final e in lab.all((e) => e.widget is Scrollable))
    if ((e.widget as Scrollable).axis == Axis.vertical &&
        e.findAncestorWidgetOfExactType<AppShell>() != null &&
        e.widget.toStringShort().isNotEmpty &&
        (ModalRoute.of(e)?.isCurrent ?? false) &&
        _isPage(e))
      ((e as StatefulElement).state as ScrollableState).position,
];

bool _isPage(Element e) {
  final box = e.renderObject;
  return box is RenderBox && box.hasSize && box.size.width > 340;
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
