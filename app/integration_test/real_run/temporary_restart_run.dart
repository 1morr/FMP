import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import '../../test/support/shell.dart';
import 'temporary_app.dart';

/// 票 074 的重開情境，接著 `temporary_run.dart` 留下的資料跑，每跑一次是一次
/// 重開 App（做到第幾步記在隔離資料目錄）：
///
/// 1. 停在試聽歌的 2:00、沒有自動播放；按播放接著播，下一首從頭播佇列的那首。
///    接著臨時播放一組分 P，停在第二段的 1:10。
/// 2. 停在第二段的 1:10；播完回到佇列，從頭播；停在 0:50。
/// 3. 沒有臨時播放：停在佇列那首的 0:50。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a restart comes back to what was playing', (tester) async {
    final app = await TemporaryApp.open(tester, fresh: false);
    final run = app.run;
    final [a, b, c, x] = TemporaryApp.songs;
    final marker = File('${(await appDataDirectory()).path}/stage');
    final stage = marker.existsSync()
        ? int.parse(marker.readAsStringSync())
        : 1;
    final (title, position) = switch (stage) {
      1 => (x, const Duration(minutes: 2)),
      2 => ('第二段', const Duration(seconds: 70)),
      _ => (a, const Duration(seconds: 50)),
    };

    expect(app.playback!.track.title, title);
    expect(app.playback!.status, PlaybackStatus.paused);
    expect(
      (app.playback!.position - position).inSeconds.abs(),
      lessThanOrEqualTo(5),
    );
    await run.wait(const Duration(seconds: 3));
    expect(app.playback!.status, PlaybackStatus.paused, reason: 'no autoplay');
    expect(app.container.read(temporaryPlayProvider) != null, stage < 3);
    await openQueue(tester);
    await run.wait(const Duration(seconds: 1));
    expect(app.upNext, stage < 3 ? [a, b, c] : [b, c]);
    await run.step('restored-$stage');
    if (stage == 3) return;

    await app.hideQueue();
    await tester.tap(find.byTooltip(t.nowPlaying.play).first);
    await app.playing(title);
    expect(
      (app.playback!.position - position).inSeconds.abs(),
      lessThanOrEqualTo(8),
    );

    if (stage == 1) {
      await tester.runAsync(app.container.read(queueProvider.notifier).next);
      await app.playing(a);
      expect(app.playback!.position, lessThan(const Duration(seconds: 5)));
      await app.search('合集');
      await playSearchResult(tester, searchResultAt(0));
      await app.playing('第一段');
      await tester.runAsync(app.container.read(queueProvider.notifier).next);
      await app.playing('第二段');
      await app.seek(const Duration(seconds: 70));
    } else {
      await app.finishInto(a);
      expect(app.container.read(temporaryPlayProvider), isNull);
      await app.seek(const Duration(seconds: 50));
    }
    await run.step('leaving-$stage');
    await app.saved();
    marker.writeAsStringSync('${stage + 1}');
  });
}
