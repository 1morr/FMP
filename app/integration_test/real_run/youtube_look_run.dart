import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/search/search.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';
import 'fake_bilibili.dart';

/// 兩個音源的畫面與播不了時的提示，用假的音源（要 `--fake`）：首頁兩張榜、搜尋頁
/// 自己多出來的 YouTube 篩選（1280×800、720×560、手機寬各一張）、直播與私人的歌
/// 跳過並說明原因、要求驗證時停在那首，按下一首照常播。
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/youtube_look_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('two sources on every width, and what is said when a YouTube '
      'track cannot play', (tester) async {
    final run = await RealRun.launch(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    Finder until(bool Function() condition) =>
        find.byWidgetPredicate((w) => w is MaterialApp && condition());
    final sizes = mac ? ['1280x800', '720x560', '390x844'] : ['phone'];
    Future<void> size(String size) async {
      if (!mac) return;
      await run.system('resize-$size', 'resize', [size]);
      await run.wait(const Duration(seconds: 1));
    }

    for (final width in sizes) {
      await size(width);
      await run.step('home-$width');
    }
    await size('1280x800');

    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(find.byTooltip(t.queue.more));
    await run.step('search-all');
    // 手機寬時這一顆在排序鈕底下，先捲進來。
    final chip = find.widgetWithText(FilterChipButton, 'YouTube');
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await run.wait(const Duration(milliseconds: 500));
    for (final width in sizes) {
      await size(width);
      final shown = await run.step('search-youtube-$width');
      expect(shown.join(), contains('YouTube 假的歌 0'));
      expect(shown.join(), isNot(contains('網易雲的歌')));
    }
    await size('1280x800');

    final tracks = [
      for (final source in container.read(searchProvider)!.sources)
        if (source.manifest.id == 'youtube') ...source.tracks,
    ];
    final queue = container.read(queueProvider.notifier);
    PlaybackFailure? failure() => container.read(playbackFailureProvider);
    await queue.add([
      tracks[FakeBilibili.youtubeLive],
      tracks[0],
      tracks[FakeBilibili.youtubePrivate],
      tracks[1],
      tracks[FakeBilibili.youtubeBlocked],
      tracks[2],
    ]);
    Future<void> plays(int index) => run.waitFor(
      until(
        () =>
            container.read(playbackProvider)?.track == tracks[index] &&
            container.read(playbackProvider)?.status ==
                PlaybackStatus.playing &&
            container.read(playbackProvider)!.position >
                const Duration(seconds: 2),
      ),
    );
    await plays(0);
    expect(failure()!.outcome, FailureOutcome.skipped);
    await run.step('live-skipped');
    await queue.next();
    await plays(1);
    await run.step('private-skipped');
    await queue.next();
    await run.waitForStatus(PlaybackStatus.failed);
    final said = await run.step('blocked-stays');
    expect(
      said.join('\n'),
      contains(t.toast.playback.sourceBlocked(source: 'YouTube')),
    );
    expect(
      container.read(queueProvider).current?.track,
      tracks[FakeBilibili.youtubeBlocked],
    );
    await queue.next();
    await plays(2);
  });
}
