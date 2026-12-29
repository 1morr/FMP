import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 票 074 對真音源的情境，跑兩次（中間不清資料）：佇列是空的，匿名搜一次
/// 「lofi」、臨時播放第 1 首到 1:00 後結束；再開一次，那首停在原處、沒有自動
/// 播放。整個過程只搜一次、播一首。跑法同 `persist_run.dart`。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a temporary track with an empty queue survives a restart', (
    tester,
  ) async {
    final (marker, expected) = (await tester.runAsync(() async {
      final file = File('${(await appDataDirectory()).path}/live_expect');
      return (file, file.existsSync() ? file.readAsStringSync() : null);
    }))!;
    final run = await RealRun.launch(tester, keepData: expected != null);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    PlaybackState? playback() => container.read(playbackProvider);

    if (expected == null) {
      await openSearch(tester);
      await tester.enterText(find.byType(TextField), 'lofi');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await run.waitFor(
        find.byWidgetPredicate((w) => w.key is ValueKey<TrackRef>),
      );
      await playSearchResult(tester, searchResultAt(0));
      await run.waitForStatus(
        PlaybackStatus.playing,
        timeout: const Duration(seconds: 60),
      );
      await tester.runAsync(
        () => container
            .read(playbackProvider.notifier)
            .seek(const Duration(minutes: 1)),
      );
      await run.wait(const Duration(seconds: 3));
      await run.step('playing');
      await tester.runAsync(() => container.read(queueSaverProvider)!.idle);
      marker.writeAsStringSync(playback()!.track.title);
      return;
    }

    expect(container.read(queueProvider).isEmpty, isTrue);
    expect(container.read(temporaryPlayProvider)!.track.title, expected);
    expect(playback()!.status, PlaybackStatus.paused);
    expect(playback()!.position.inSeconds, inInclusiveRange(54, 70));
    await run.wait(const Duration(seconds: 3));
    expect(playback()!.status, PlaybackStatus.paused);
    await run.step('restored');
  });
}
