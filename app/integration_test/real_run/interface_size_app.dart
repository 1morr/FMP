import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/main.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/scratch_data.dart';
import '../../tool/perf/mac_process.dart';
import 'fake_bilibili.dart';
import 'scale_pages_app.dart' show deliver;

/// 票 073：真的 App（[runFmp]、真的資料庫、假的音源），視窗拉大時介面跟著放大，在設定
/// 選固定的大小，重開還在。用系統截圖，拍得到紅綠燈。`flutter test` 一定先建它自己的
/// binding，接不上縮放，所以不是 `*_run.dart` 的情境，自己跑。
///
///     flutter build macos --profile -t integration_test/real_run/interface_size_app.dart --dart-define=FMP_SCRATCH_DATA=fmp-real-run
///     integration_test/real_run/scale_run.py <FMP Dev.app> <輸出目錄>
///     integration_test/real_run/scale_run.py <FMP Dev.app> <輸出目錄> FMP_RESTART=1
///
/// 第二次接著第一次的資料開。視窗會拉到 2560 寬，露在最上面但不搶前景。
Future<void> main() async {
  FmpBinding.ensureInitialized();
  final restart = Platform.environment['FMP_RESTART'] == '1';
  final checks = <String>[];
  var how = 'ok';
  try {
    await useScratchData(fresh: !restart, howToRun: 'see the file header');
    HttpOverrides.global = await FakeBilibili.start();
    await runFmp();
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    await _wait(1500);
    final navigator = _find((w) => w is Navigator && w.key != null)!;
    final container = ProviderScope.containerOf(navigator);
    final window = MacWindow.main()..show();

    Future<void> at(
      String name,
      double width,
      double height,
      double scale,
    ) async {
      window.resize(0, width, height);
      await _wait(1200);
      final now = InterfaceScale.of(navigator);
      checks.add(
        jsonEncode({
          'check': name,
          'ok': (now - scale).abs() < .003,
          'saw': now,
          'window': '${width.round()}x${height.round()}',
        }),
      );
      await _shot('$name-${width.round()}x${height.round()}.png');
    }

    if (restart) {
      await at('restarted', 1440, 810, 1.4);
    } else {
      await at('auto', 1440, 810, 1);
      await at('auto', 2000, 1055, 1.1);
      await at('auto', 2560, 1320, 1.2);
      GoRouter.of(navigator).go(Destination.settings.path);
      await container
          .read(interfaceSizeProvider.notifier)
          .set(InterfaceSize.percent140);
      await at('fixed', 2560, 1320, 1.4);
      await at('fixed', 1100, 800, 1.4);
      await at('fixed', 700, 800, 700 / 600);
      await at('fixed', 560, 800, 1);
    }
  } on Object catch (error, stack) {
    how = '$error\n$stack';
  }
  await deliver('checks.jsonl', utf8.encode('${checks.join('\n')}\n'));
  await deliver('done', utf8.encode(how));
  exit(0);
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _shot(String name) => deliver('shot/$name', utf8.encode('$pid'));

Element? _find(bool Function(Widget widget) test) {
  Element? found;
  void visit(Element element) {
    if (found != null) return;
    if (test(element.widget)) {
      found = element;
    } else {
      element.visitChildren(visit);
    }
  }

  WidgetsBinding.instance.rootElement!.visitChildren(visit);
  return found;
}
