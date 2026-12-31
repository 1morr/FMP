import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/mix/mix.dart';
import 'package:fmp/mix/mix_pool.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'driver.dart';

/// 接著 `mix_run.dart --fake` 的資料重開（票 088）：大卡還是停下的那首，不自己出聲；
/// 按播放接著播，之後照樣補歌；走過很久的從佇列拿掉，佇列不會一直長。
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/mix_restart_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the mix goes on after opening again', (tester) async {
    final run = await RealRun.launch(tester, keepData: true);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    final play = find.byTooltip(t.home.mix.play);
    await run.waitFor(play);
    expect(find.byType(FilterChipButton), findsWidgets);
    final queue = container.read(queueProvider);
    final parked = container.read(playbackProvider)!;
    expect(parked.playing, isFalse);
    expect(
      container.read(mixCardProvider(null))!.tracks.first,
      queue.current!.track,
    );
    await run.step('parked');
    await tester.tap(play);
    await run.waitForStatus(PlaybackStatus.playing);
    expect(container.read(playbackProvider)!.track, parked.track);
    expect(container.read(playingSourceProvider), const Mix(null));
    final before = queue.entries.length;
    for (var i = 0; i < 20; i++) {
      await container.read(queueProvider.notifier).next();
      await run.wait(const Duration(milliseconds: 100));
    }
    await run.waitForStatus(PlaybackStatus.playing);
    final after = container.read(queueProvider);
    // ignore: avoid_print -- 量到的留在實跑的輸出裡。
    print(
      '[mix] opened again at ${parked.position.inSeconds}s of the same song; '
      '20 songs later $before became ${after.entries.length} queued, '
      '${after.entries.length - 1 - after.currentIndex!} to come',
    );
    expect(after.entries.length, greaterThan(before));
    await run.step('goes-on');
    for (var i = 0; i < 60; i++) {
      await container.read(queueProvider.notifier).next();
      await run.wait(const Duration(milliseconds: 100));
      // 使用者自己加的一直留著，只數隨心聽放的。
      expect(
        container.read(queueSourceProvider)!.entries.length,
        lessThanOrEqualTo(mixKeepPlayed + mixBatch + mixLowWater + 1),
      );
    }
    await run.waitForStatus(PlaybackStatus.playing);
    final long = container.read(queueProvider);
    final song = long.current!;
    // ignore: avoid_print -- 量到的留在實跑的輸出裡。
    print(
      '[mix] 60 songs later: ${long.entries.length} queued, '
      '${long.currentIndex} played, '
      '${long.entries.length - 1 - long.currentIndex!} to come',
    );
    await run.step('long');
    await container.read(queueProvider.notifier).previous();
    await run.waitForStatus(PlaybackStatus.playing);
    expect(
      container.read(playbackProvider)!.track,
      long.entries[long.currentIndex! - 1].track,
    );
    await container.read(queueProvider.notifier).next();
    await run.waitForStatus(PlaybackStatus.playing);
    expect(container.read(queueProvider).current, song);
    // ignore: avoid_print -- 量到的留在實跑的輸出裡。
    print('[mix] previous and next: one song back, and here again');
  });
}
