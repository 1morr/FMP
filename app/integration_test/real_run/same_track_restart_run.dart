import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import '../../test/support/shell.dart';
import 'temporary_app.dart';

/// 接著 `same_track_run.dart` 的資料重開：停在甲歌的 2:00，按下一首要從頭播
/// 佇列裡的甲歌。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('next starts the queue track over after a restart', (
    tester,
  ) async {
    final app = await TemporaryApp.open(tester, fresh: false);
    final a = TemporaryApp.songs.first;
    expect(app.playback!.track.title, a);
    expect(app.playback!.status, PlaybackStatus.paused);
    expect(
      (app.playback!.position.inSeconds - 120).abs(),
      lessThanOrEqualTo(5),
    );
    expect(app.container.read(temporaryPlayProvider), isNotNull);
    await openQueue(tester);
    await app.run.wait(const Duration(seconds: 1));
    await app.run.step('restored');

    await app.hideQueue();
    await tester.tap(find.byTooltip(t.nowPlaying.next).first);
    await app.playing(a);
    expect(app.container.read(temporaryPlayProvider), isNull);
    expect(app.playback!.position, lessThan(const Duration(seconds: 5)));
    await app.run.step('after-next');
  });
}
