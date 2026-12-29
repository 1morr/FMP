import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import '../../test/support/shell.dart';
import 'temporary_app.dart';

/// 接著 `quit_run.dart`：重開後循環還是列表循環。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the repeat mode survived quitting', (tester) async {
    final app = await TemporaryApp.open(tester, fresh: false);
    expect(app.container.read(queueProvider).repeat, Repeat.all);
    await openQueue(tester);
    await app.run.wait(const Duration(seconds: 1));
    await app.run.step('after-quit');
  });
}
