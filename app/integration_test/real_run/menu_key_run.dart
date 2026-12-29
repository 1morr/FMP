import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show TextField;

import '../../test/support/shell.dart';
import 'driver.dart';

/// 真的按鍵能不能只靠鍵盤打開一首的選單：搜尋後按真的 Tab 走進結果的清單，
/// 再按真的 Shift+F10（系統送的，不是 `flutter_test` 模擬的）。Windows 用：
///
///     dart run tool/real_run.dart -d windows --fake integration_test/real_run/menu_key_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('real Tab and Shift+F10 open the menu of a search result', (
    tester,
  ) async {
    final run = await RealRun.launch(tester);
    // 視窗不在前景時 Flutter 不移動焦點。
    await run.system('foreground', 'foreground');
    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(find.byTooltip(t.queue.more));

    bool inList() =>
        FocusManager.instance.primaryFocus?.debugLabel == 'search results';
    for (var i = 0; i < 15 && !inList(); i++) {
      await run.system('tab', 'press-key', ['tab']);
      await run.wait(const Duration(milliseconds: 200));
      // ignore: avoid_print -- 焦點走過哪裡留在實跑的輸出裡。
      print('[focus] ${FocusManager.instance.primaryFocus?.debugLabel}');
    }
    expect(inList(), isTrue);

    await run.system('shift-f10', 'press-key', ['shift-f10']);
    await run.waitFor(find.text(t.queue.actions.addToQueue));
    await run.step('menu');
  });
}
