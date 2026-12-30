import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/search/search.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 真的 YouTube，請求最少：搜一次、捲到第二頁、播一首。從頭不跳播過 70 秒（被擋的
/// client 約 60 秒才斷，票 079），再跳到中間與結尾，播完接下一首。遇到要求驗證就
/// 停，不要重跑（決定 0160）。
///
/// 截圖不能進 repo 的：首頁（`01-launch`）的榜看得出這台機器在哪個地區。
///
///     dart run tool/real_run.dart -d macos integration_test/real_run/youtube_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('search YouTube once, page once, play one through, go on', (
    tester,
  ) async {
    final run = await RealRun.launch(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    Finder until(bool Function() condition) =>
        find.byWidgetPredicate((w) => w is MaterialApp && condition());
    List<Object> pages() => [
      for (final source in container.read(searchProvider)?.sources ?? const [])
        if (source.manifest.id == 'youtube') ...source.pages,
    ];

    await openSearch(tester);
    await tester.enterText(
      find.byType(TextField),
      'rick astley never gonna give you up',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(until(() => pages().isNotEmpty));
    await tester.tap(find.text('YouTube').first);
    await run.waitFor(find.byTooltip(t.queue.more));
    await run.wait(const Duration(seconds: 2)); // 封面
    await run.step('search');

    final tracks = [
      for (final source in container.read(searchProvider)!.sources)
        if (source.manifest.id == 'youtube') ...source.tracks,
    ];
    for (var i = 0; i < 20 && pages().length < 2; i++) {
      await tester.drag(searchResultAt(2), const Offset(0, -400));
      await run.wait(const Duration(milliseconds: 500));
    }
    expect(pages().length, greaterThan(1));
    await run.step('second-page');

    PlaybackState playing() => container.read(playbackProvider)!;
    Future<void> reaches(Duration position, {int seconds = 30}) => run.waitFor(
      until(() {
        final now = playing();
        expect(now.status, isNot(PlaybackStatus.failed));
        return now.status == PlaybackStatus.playing && now.position > position;
      }),
      timeout: Duration(seconds: seconds),
    );
    await container.read(queueProvider.notifier).add([tracks[0], tracks[1]]);
    await reaches(const Duration(seconds: 70), seconds: 100);
    await run.step('past-70-seconds');

    final player = container.read(playbackProvider.notifier);
    final length = playing().duration!;
    await player.seek(length ~/ 2);
    await reaches(length ~/ 2 + const Duration(seconds: 2));
    await player.seek(length - const Duration(seconds: 6));
    await run.waitFor(
      until(
        () =>
            playing().track == tracks[1] &&
            playing().status == PlaybackStatus.playing &&
            playing().position > const Duration(seconds: 1),
      ),
    );
    expect(container.read(playbackFailureProvider), isNull);
    await run.step('next-track');
  });
}
