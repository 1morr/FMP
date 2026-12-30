import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/interface_scale.dart';

import 'driver.dart';
import 'scaled_binding.dart';

/// 接著 `interface_size_run.dart` 留下的資料開，就是重開 App：還是 140%。
void main() {
  ScaledIntegrationBinding.ensureInitialized();

  testWidgets('the chosen size is still there after a restart', (tester) async {
    final run = await RealRun.launch(tester, keepData: true);
    await run.system('resize', 'resize', ['1440x810']);
    await run.step('restarted');
    expect(
      InterfaceScale.of(tester.element(find.byType(Navigator).first)),
      1.4,
    );
  });
}
