import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'temporary_app.dart';

/// ISSUES 61 的前半：甲歌播到 1:42 就關掉。接著跑 `stale_place_restart_run.dart`。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a song left in the middle', (tester) async {
    final app = await TemporaryApp.open(tester, fresh: true);
    await app.search();
    await app.addToQueue(0);
    await app.playing(TemporaryApp.songs.first);
    await app.seek(const Duration(seconds: 102));
    await app.run.step('left-at-1-42');
    await app.saved();
  });
}
