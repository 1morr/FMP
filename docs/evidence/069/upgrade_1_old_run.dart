// 在改版前的程式（bb4fe836）裡跑：選強調色、深色、倒退 30 秒，存一份佇列與搜尋紀錄。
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

import 'driver.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('the old version saves its data', (tester) async {
    final run = await RealRun.launch(tester);
    final c = ProviderScope.containerOf(tester.element(find.byType(FmpApp)));
    await tester.runAsync(() async {
      await c.read(accentProvider.notifier).set(Accent.violet);
      await c.read(themeModeProvider.notifier).set(ThemeMode.dark);
      await c
          .read(temporaryPlayRewindProvider.notifier)
          .set(const Duration(seconds: 30));
      final queue = Queue.empty.add([
        for (var i = 1; i <= 30; i++)
          Track(
            ref: TrackRef(pluginId: 'bilibili', trackId: 'old$i'),
            title: 'Old song $i',
            author: 'Artist $i',
            duration: const Duration(minutes: 4),
          ),
      ]).jumpTo(4);
      await c
          .read(queueStoreProvider)!
          .save(queue, const Duration(seconds: 83));
      await c.read(searchHistoryStoreProvider)!.record('夜行', DateTime.now());
    });
    await run.step('old');
  });
}
