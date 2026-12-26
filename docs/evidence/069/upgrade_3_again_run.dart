// 再重開一次：面板寬度還在；雙擊左緣回到預設。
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
  testWidgets('the panel width survives a restart', (tester) async {
    final run = await RealRun.launch(tester, keepData: true);
    await run.system('resize', 'resize', ['1280x800']);
    await run.wait(const Duration(seconds: 1));
    double width() => tester.getSize(find.byType(QueuePanel)).width;
    expect(width(), 420);
    await run.step('again');
    final at = Offset(tester.getCenter(find.byType(QueuePanelHandle)).dx, 300);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(at);
    await run.wait(const Duration(seconds: 1));
    expect(width(), 320);
  });
}
