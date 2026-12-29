import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import '../../test/support/shell.dart';
import 'temporary_app.dart';

/// 票 074 第一輪打回的那條（假音源，見 `temporary_app.dart`）：8 首播到第 5 首，
/// 開隨機、試聽別的、把一首「下一首播放」，再關掉隨機。接下來是插入的那首、
/// 第 5 到第 8 首，播過的 1 到 4 不再排回來。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('turning shuffle off during temporary play goes on from the '
      'interrupted track', (tester) async {
    final app = await TemporaryApp.open(tester, fresh: true);
    final run = app.run;
    final [_, inserted, _, detour] = TemporaryApp.songs;
    final titles = [for (var i = 1; i <= 8; i++) '第$i首'];
    final queue = app.container.read(queueProvider.notifier);
    await tester.runAsync(() async {
      await queue.add([
        for (final title in titles)
          Track(
            ref: TrackRef(pluginId: 'bilibili', trackId: TemporaryApp.bvid(0)),
            title: title,
            author: '測試作者',
            duration: const Duration(seconds: 200),
          ),
      ]);
      await queue.playAt(4);
    });
    await app.playing(titles[4]);

    await tester.tap(find.byTooltip(t.playMode.shuffle).first);
    await app.search();
    await playSearchResult(tester, searchResultAt(3));
    await app.playing(detour);
    await tester.tap(find.byTooltip(t.queue.more).at(1));
    await run.waitFor(find.text(t.queue.actions.playNext));
    await run.wait(const Duration(seconds: 1));
    await tester.tap(find.text(t.queue.actions.playNext));
    await run.wait(const Duration(seconds: 1));
    await openQueue(tester);
    await run.wait(const Duration(seconds: 1));
    expect(app.upNext.first, inserted);
    expect(app.upNext, hasLength(9));
    await run.step('shuffled');

    await app.hideQueue();
    await tester.tap(find.byTooltip(t.playMode.shuffle).first);
    await run.wait(const Duration(seconds: 1));
    await openQueue(tester);
    await run.wait(const Duration(seconds: 1));
    expect(app.upNext, [inserted, ...titles.skip(4)]);
    await run.step('unshuffled');
  });
}
