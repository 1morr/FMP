import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/ui/settings/settings_page.dart';
import 'package:fmp/ui/shell/destination.dart';

import '../../test/support/shell.dart';
import 'driver.dart';
import 'scaled_binding.dart';

/// 票 073：視窗拉大時介面跟著放大，在設定選固定的大小；後半
/// `interface_size_restart_run.dart` 看重開還在。系統截圖拍得到紅綠燈。視窗會拉到
/// 2560×1400，佔滿螢幕。
///
///     dart run tool/device_lock.dart -- bash -c 'for s in interface_size interface_size_restart; do dart run tool/real_run.dart -d macos --fake --out <目錄>/$s integration_test/real_run/${s}_run.dart || exit 1; done'
void main() {
  ScaledIntegrationBinding.ensureInitialized();

  testWidgets('the interface grows with the window or stays at a chosen size', (
    tester,
  ) async {
    final run = await RealRun.launch(tester);
    double scale() =>
        InterfaceScale.of(tester.element(find.byType(Navigator).first));

    for (final (size, expected) in [
      ('1440x810', 1.0),
      ('2000x1055', 1.1),
      ('2560x1400', 1.2),
    ]) {
      await run.system('resize-$size', 'resize', [size]);
      await run.step('home-$size');
      expect(scale(), closeTo(expected, .002));
    }

    await openDestination(tester, Destination.settings);
    await run.waitFor(find.byType(SettingsPage));
    await tester.tap(find.text(t.settings.interfaceSizeAuto));
    await run.step('menu');
    await tester.tap(find.text('140%'));
    await run.step('fixed-140');
    expect(scale(), 1.4);

    // 固定的大小在中寬度：細欄變寬，紅綠燈還在中間；再窄就退到放得下的大小。
    for (final (size, expected) in [
      ('1100x800', 1.4),
      ('700x800', 700 / 600),
      ('560x800', 1.0),
      ('1440x810', 1.4),
    ]) {
      await run.system('resize-$size', 'resize', [size]);
      await run.step('fixed-$size');
      expect(scale(), closeTo(expected, .002));
    }
  });
}
