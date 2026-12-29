import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'temporary_app.dart';

/// 票 074 的情境（假音源、本機假 CDN，見 `temporary_app.dart`）：臨時播放時
/// 被打斷的那首和其他列一樣、能拖、輪到時從頭播；最後停在試聽歌的 2:00 結束。
/// 接著跑 `temporary_restart_run.dart` 三次驗重開：
///
///     dart run tool/device_lock.dart -- bash -c 'dart run tool/real_run.dart -d macos --out <暫存目錄>/1 integration_test/real_run/temporary_run.dart && for i in 2 3 4; do dart run tool/real_run.dart -d macos --out <暫存目錄>/$i integration_test/real_run/temporary_restart_run.dart || exit 1; done'
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('temporary play starts the interrupted track over and lets it '
      'move', (tester) async {
    final app = await TemporaryApp.open(tester, fresh: true);
    final run = app.run;
    final [a, b, c, x] = TemporaryApp.songs;

    // 和其他列一樣；按下一首從頭播它。
    await app.interrupt();
    expect(app.upNext, [a, b, c]);
    expect(
      tester.getSize(app.row(a)).height,
      tester.getSize(app.row(b)).height,
    );
    final lines = await run.step('queue-temporary');
    expect(lines.where((line) => line.startsWith('1:42 /')), isEmpty);
    await tester.runAsync(app.container.read(queueProvider.notifier).next);
    await app.playing(a);
    expect(app.playback!.position, lessThan(const Duration(seconds: 5)));

    // 拖到它上面：停在那裡，預載跟著換，播完依畫面的順序從頭播。
    await app.interrupt();
    app.requested.clear();
    await app.drag(b, -0.8);
    expect(app.upNext, [b, a, c]);
    await run.step('dragged-above');
    await app.waitUntil(
      () => app.requested.contains('cid=11'),
      reason: 'preloads the dragged track: ${app.requested}',
    );
    await app.finishInto(b);
    await app.finishInto(a);
    await app.finishInto(c);

    // 拖到最後。
    await app.interrupt();
    await app.drag(a, 2.4);
    expect(app.upNext, [b, c, a]);
    await run.step('dragged-to-end');
    await app.finishInto(b);
    await app.finishInto(c);
    await app.finishInto(a);

    // 鍵盤（桌面）：⌥↓ 移它，⌥↑ 把別首移到它前面。點它馬上從頭播。
    await app.interrupt();
    if (find.byKey(const Key('player-collapse')).evaluate().isEmpty) {
      Future<void> alt(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await run.wait(const Duration(milliseconds: 500));
      }

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(app.row(a));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await run.wait(const Duration(milliseconds: 500));
      await alt(LogicalKeyboardKey.arrowDown);
      expect(app.upNext, [b, a, c]);
      await alt(LogicalKeyboardKey.arrowUp);
      expect(app.upNext, [a, b, c]);
      await run.step('keyboard');
    }
    await tester.tap(app.row(a));
    await app.playing(a);
    expect(app.playback!.position, lessThan(const Duration(seconds: 5)));
    await run.step('clicked');

    // 設定裡沒有「臨時播放結束後」，「播放」整塊不出現。
    final settings = await app.openSettings('settings');
    expect(settings, isNot(contains('播放')));
    expect(settings, isNot(contains('臨時播放結束後')));

    // 停在試聽歌的 2:00 結束 App。
    await app.interrupt();
    await app.seek(const Duration(minutes: 2));
    await run.step('before-restart');
    await app.saved();
    expect(app.playback!.status, PlaybackStatus.playing);
    expect(app.playback!.track.title, x);
  });
}
