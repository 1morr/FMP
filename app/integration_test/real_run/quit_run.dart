import 'dart:ui' show AppExitType;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import 'temporary_app.dart';

/// 票 074：改了循環馬上正常關掉 App（假音源，見 `temporary_app.dart`）。用
/// `exitApplication`，和使用者按 ⌘Q 一樣先問 App 能不能結束。App 真的會結束，
/// 所以這一段 `flutter test` 會報連線中斷，是預期的；接著跑
/// `quit_restart_run.dart` 看循環還在。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('quitting right after changing repeat', (tester) async {
    final app = await TemporaryApp.open(tester, fresh: true);
    await app.search();
    await app.addToQueue(0);
    await app.playing(TemporaryApp.songs.first);

    app.container.read(queueProvider.notifier).cycleRepeat();
    expect(app.container.read(queueProvider).repeat, Repeat.all);
    // ignore: avoid_print -- 實跑的輸出裡看得到是走到這裡才結束的。
    print('[quit] repeat changed, asking to exit');
    await tester.runAsync(() async {
      await ServicesBinding.instance.exitApplication(AppExitType.cancelable);
      await Future<void>.delayed(const Duration(seconds: 15));
    });
    fail('the app did not exit');
  });
}
