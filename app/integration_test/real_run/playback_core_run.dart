import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 播放核心的實跑：匿名搜一次「lofi」，前 2 首加入佇列（第 1 首開始播），按
/// 畫面上的暫停、播放、下一首，每一步讀回狀態與位置。
///
///     dart run tool/real_run.dart -d macos integration_test/real_run/playback_core_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('search, play, pause, resume and next on Bilibili', (
    tester,
  ) async {
    final run = await RealRun.launch(tester);
    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final more = find.byTooltip(t.queue.more);
    await run.waitFor(more);
    final container = ProviderScope.containerOf(tester.element(more.first));
    PlaybackState playback() => container.read(playbackProvider)!;
    final watch = Stopwatch();
    final seen = <String>[];
    container.listen(playbackProvider, (previous, next) {
      if (previous?.status == next?.status) return;
      seen.add('${watch.elapsedMilliseconds}ms ${next?.status.name}');
    });

    Future<void> wait(Duration duration) =>
        tester.runAsync(() => Future<void>.delayed(duration));

    /// 位置真的在前進。
    Future<void> sounding(String what) async {
      await run.waitForStatus(PlaybackStatus.playing);
      final from = playback().position;
      await wait(const Duration(seconds: 3));
      expect(playback().status, PlaybackStatus.playing);
      expect(playback().position, greaterThan(from));
      // ignore: avoid_print -- 每一步的結果留在實跑的輸出裡。
      print('[real run] $what: ${playback()}; ${seen.join(', ')}');
      seen.clear();
    }

    final second = searchResultTitle(tester, 1);
    watch.start();
    for (final index in [0, 1]) {
      await tester.tap(more.at(index));
      await run.waitFor(find.text(t.queue.actions.addToQueue));
      // 手機的選單從底下滑上來，停好才按得到。
      await run.wait(const Duration(milliseconds: 600));
      await tester.tap(find.text(t.queue.actions.addToQueue));
      await run.waitFor(
        find.byWidgetPredicate(
          (_) =>
              container.read(queueProvider).entries.length == index + 1 &&
              find.text(t.queue.actions.addToQueue).evaluate().isEmpty,
        ),
      );
    }
    await sounding('playing');
    await run.step('playing');
    if (Platform.isWindows) {
      expect(await run.system('panel', 'panel'), isNot(contains('cover=none')));
    }

    await tester.tap(find.byTooltip(t.nowPlaying.pause).first);
    await run.waitForStatus(PlaybackStatus.paused);
    final pausedAt = playback().position;
    await wait(const Duration(seconds: 3));
    expect(playback().status, PlaybackStatus.paused);
    // 播放器停下來時報的位置會和推算的差一點點。
    expect(
      (playback().position - pausedAt).abs(),
      lessThan(const Duration(milliseconds: 300)),
    );
    await run.step('paused');

    watch.reset();
    await tester.tap(find.byTooltip(t.nowPlaying.play).first);
    await sounding('resumed from $pausedAt');
    expect(
      playback().position - pausedAt,
      lessThan(const Duration(seconds: 6)),
    );

    watch.reset();
    await tester.tap(find.byTooltip(t.nowPlaying.next).first);
    await sounding('next');
    expect(playback().track.title, second);
    await run.step('next');
    if (Platform.isWindows) await run.system('panel-next', 'panel');
  });
}
