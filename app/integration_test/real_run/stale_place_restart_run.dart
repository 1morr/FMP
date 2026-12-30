import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import 'temporary_app.dart';

/// ISSUES 61：接著 `stale_place_run.dart` 的資料重開，清空佇列，再從搜尋結果加回
/// 同一首：是新加的，要從頭播。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the same song added again after a restart', (tester) async {
    final app = await TemporaryApp.open(tester, fresh: false);
    final a = TemporaryApp.songs.first;
    expect(app.playback!.track.title, a);
    expect(app.playback!.status, PlaybackStatus.paused);
    expect(app.playback!.position, greaterThan(const Duration(seconds: 90)));
    await app.run.step('restored');

    await tester.runAsync(
      () => app.container.read(queueProvider.notifier).clear(),
    );
    await app.search();
    await app.addToQueue(0);
    await app.playing(a);
    final at = app.playback!.position;
    // ignore: avoid_print -- 量到的數字留在實跑的輸出裡。
    print('[real run] added again, playing at $at');
    await app.run.step('added-again');
    expect(at, lessThan(const Duration(seconds: 15)));
  });
}
