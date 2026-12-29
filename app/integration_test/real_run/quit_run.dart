import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import 'temporary_app.dart';

/// 票 074：改了循環馬上正常關掉 App（假音源，見 `temporary_app.dart`）。印出
/// `quit now` 之後由外面對這個行程呼叫 `NSRunningApplication.terminate()`
/// （和 ⌘Q 一樣先問 App；`ServicesBinding.exitApplication` 在整合測試裡只回
/// cancel）。App 真的會結束，所以這一段 `flutter test` 會報失敗，是預期的；
/// 接著跑 `quit_restart_run.dart` 看循環還在。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('quitting right after changing repeat', (tester) async {
    final app = await TemporaryApp.open(tester, fresh: true);
    await app.search();
    await app.addToQueue(0);
    await app.playing(TemporaryApp.songs.first);

    // 在 App 自己的 `ExitGuard` 之後被問：印得出來就代表框架問過、存檔也等
    // 完了。
    final asked = AppLifecycleListener(
      onExitRequested: () async {
        // ignore: avoid_print -- 實跑的輸出裡看得到走的是正常結束。
        print('[quit] the app was asked to exit and is about to');
        return AppExitResponse.exit;
      },
    );
    addTearDown(asked.dispose);

    app.container.read(queueProvider.notifier).cycleRepeat();
    expect(app.container.read(queueProvider).repeat, Repeat.all);
    // ignore: avoid_print -- 外面看到這行就送結束要求。
    print('[quit] repeat changed, quit now');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 30)),
    );
    fail('the app did not exit');
  });
}
