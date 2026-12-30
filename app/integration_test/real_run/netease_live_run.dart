import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/search/search.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/search/search_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 網易雲（票 078），真的音源：搜一次、播一首免費的歌，聽得到就停。每個平台只跑
/// 一次，不重試。
///
///     dart run tool/real_run.dart -d macos integration_test/real_run/netease_live_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a free NetEase song is found and plays', (tester) async {
    final run = await RealRun.launch(tester);
    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'The truth that you leave');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SearchPage)),
    );
    await run.waitFor(
      find.byWidgetPredicate(
        (w) =>
            w is MaterialApp &&
            (container
                    .read(searchProvider)
                    ?.sources
                    .any(
                      (s) => s.manifest.id == 'netease' && s.tracks.isNotEmpty,
                    ) ??
                false),
      ),
    );
    final chip = find.widgetWithText(FilterChipButton, '網易雲音樂');
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await run.wait(const Duration(seconds: 1));
    await run.step('search');

    final track = searchResultTrack(tester, 0);
    await playSearchResult(tester, searchResultAt(0));
    await run.waitForStatus(PlaybackStatus.playing);
    PlaybackState playback() => container.read(playbackProvider)!;
    await run.waitFor(
      find.byWidgetPredicate(
        (w) =>
            w is MaterialApp &&
            playback().position > const Duration(seconds: 3),
      ),
    );
    await run.step('playing');
    expect(playback().track.ref, track.ref);
    // 整首的長度，不是試聽片段。
    // ignore: avoid_print -- 留在實跑的輸出裡。
    print(
      '[netease] ${track.duration} at ${playback().position}, '
      '${playback().stream?.codec} ${playback().stream?.bitrate}',
    );
    expect(find.text(t.nowPlaying.play), findsNothing);
    await tester.runAsync(
      () => container.read(playbackProvider.notifier).pause(),
    );
  });
}
