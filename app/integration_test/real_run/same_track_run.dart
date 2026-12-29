import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../test/support/shell.dart';
import 'temporary_app.dart';

/// 票 074 資料檢查打回的第 5 條（假音源，見 `temporary_app.dart`）：臨時播放的
/// 和佇列裡要回去的是同一首。甲歌播到 1:42，試聽別的，再點甲歌（於是臨時播放
/// 的是甲歌），播到 2:00 結束。接著跑 `same_track_restart_run.dart`。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the queue track played temporarily', (tester) async {
    final app = await TemporaryApp.open(tester, fresh: true);
    final [a, b, _, x] = TemporaryApp.songs;
    await app.search();
    for (final i in [0, 1]) {
      await app.addToQueue(i);
    }
    await app.playing(a);
    await app.seek(const Duration(seconds: 102));
    await playSearchResult(tester, searchResultAt(3));
    await app.playing(x);
    await playSearchResult(tester, searchResultAt(0));
    await app.playing(a);
    expect(app.upNext, [a, b]);
    await app.seek(const Duration(minutes: 2));
    await openQueue(tester);
    await app.run.wait(const Duration(seconds: 1));
    await app.run.step('same-track');
    await app.saved();
  });
}
