// 接著用新版打開同一份資料（keepData），再把佇列面板拖寬 100。
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/data/search_history_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/search/search_history.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fmp/ui/shell/queue_panel.dart';

import 'driver.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('the new version keeps the data', (tester) async {
    final run = await RealRun.launch(tester, keepData: true);
    await run.system('resize', 'resize', ['1280x800']);
    final c = ProviderScope.containerOf(tester.element(find.byType(FmpApp)));
    expect(c.read(themeModeProvider), ThemeMode.dark);
    expect(c.read(temporaryPlayRewindProvider), const Duration(seconds: 30));
    final queue = c.read(queueProvider);
    expect(queue.entries, hasLength(30));
    expect(queue.current!.track.title, 'Old song 5');
    expect(c.read(playbackProvider)!.position, const Duration(seconds: 83));
    expect(await tester.runAsync(() => c.read(searchHistoryProvider.future)), [
      '夜行',
    ]);
    await run.step('new');
    double width() => tester.getSize(find.byType(QueuePanel)).width;
    expect(width(), 320);
    await tester.dragFrom(
      Offset(tester.getCenter(find.byType(QueuePanelHandle)).dx, 300),
      const Offset(-100, 0),
      kind: PointerDeviceKind.mouse,
    );
    await run.wait(const Duration(seconds: 1));
    expect(width(), 420);
    await run.step('new-wider');
  });
}
