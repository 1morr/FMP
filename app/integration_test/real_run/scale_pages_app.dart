import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:fmp/app/router.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../tool/perf/mac_process.dart';
import 'window_app.dart';

/// 票 073：把每一頁在各種視窗大小、深淺色各存一張圖，改前改後逐像素比。畫面是真的，
/// 資料是假的（[openWindowApp]）。視窗幾乎透明、不收滑鼠、不搶前景；圖是 Flutter 自己
/// 照螢幕的像素畫的，不經系統截圖，不會拍到別的視窗。
///
///     flutter build macos --profile -t integration_test/real_run/scale_pages_app.dart
///     integration_test/real_run/scale_run.py <FMP Dev.app> <輸出目錄> FMP_SIZES=1440x810,1200x700
///
/// `FMP_PAGES`（逗號分隔，例如 `home,player`）只拍那幾頁；`FMP_CROP=1200x500` 只拍左上角、
/// `FMP_SETTLE=80` 換大小後只等這麼多毫秒，連拍拖動用；`FMP_THEMES` 是
/// `dark,light`。做完交一個 `done` 檔並結束。
Future<void> main() async {
  final env = Platform.environment;
  try {
    // 暫停著，畫面才是靜止的。
    final app = await openWindowApp(status: PlaybackStatus.paused);
    final router = GoRouter.of(app.navigator);
    final window = MacWindow.main()..floatUnseen();
    WidgetsBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    final settle = int.parse(env['FMP_SETTLE'] ?? '1200');
    final only = env['FMP_PAGES']?.split(',');
    final pages = {
      for (final d in Destination.values) d.name: d.path,
      'player': playerPath,
    }..removeWhere((name, _) => !(only?.contains(name) ?? true));
    for (final theme in (env['FMP_THEMES'] ?? 'dark,light').split(',')) {
      await app.container
          .read(themeModeProvider.notifier)
          .set(ThemeMode.values.byName(theme));
      for (final size in env['FMP_SIZES']!.split(',')) {
        final [width, height] = [
          for (final side in size.split('x')) double.parse(side),
        ];
        window.resize(0, width, height);
        for (final MapEntry(key: name, value: path) in pages.entries) {
          if (path == playerPath) {
            unawaited(router.push(path));
          } else {
            router.go(path);
          }
          await Future<void>.delayed(Duration(milliseconds: settle));
          final view = WidgetsBinding.instance.platformDispatcher.views.first;
          final now = view.physicalSize / view.devicePixelRatio;
          if (now != Size(width, height)) {
            throw StateError('the window is ${now.width}x${now.height}');
          }
          await capture('$theme-$size-$name.png', crop: env['FMP_CROP']);
          if (path == playerPath) {
            router.pop();
            await Future<void>.delayed(const Duration(milliseconds: 800));
          }
        }
      }
    }
    await deliver('done', utf8.encode('ok'));
  } on Object catch (error, stack) {
    await deliver('done', utf8.encode('$error\n$stack'));
  }
  exit(0);
}

/// 把一個檔交給 `scale_run.py`：App 在沙盒裡，自己寫不到外面。
Future<void> deliver(String name, List<int> bytes) async {
  final client = HttpClient();
  final request = await client.openUrl(
    'POST',
    Uri.parse('http://127.0.0.1:${Platform.environment['FMP_PORT']}/$name'),
  );
  request.contentLength = bytes.length;
  request.add(bytes);
  await (await request.close()).drain<void>();
  client.close();
}

/// 現在的畫面，一個實體像素一點，存成 [name]。
///
/// [crop] 是 `1200x500` 這種，只要左上角那一塊。
Future<void> capture(String name, {String? crop}) async {
  final view = WidgetsBinding.instance.renderViews.single;
  // ignore: invalid_use_of_protected_member -- 要整個畫面，沒有公開的拿法
  final layer = view.layer! as OffsetLayer;
  final image = await layer.toImage(
    Offset.zero &
        switch (crop?.split('x')) {
          [final width, final height] => Size(
            double.parse(width),
            double.parse(height),
          ),
          _ => view.flutterView.physicalSize,
        },
  );
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  await deliver(name, png!.buffer.asUint8List());
}
