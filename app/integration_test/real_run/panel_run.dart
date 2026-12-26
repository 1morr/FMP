import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/queue_panel.dart';
import 'package:integration_test/integration_test.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 真的開 App（首頁照常抓一次榜），播榜上第一首；macOS 在寬版（1280×800）
/// 收起、打開佇列面板，中寬度（960×720）叫出、收起浮動面板，各截動畫中途與
/// 結束；再截音樂庫的空狀態（深淺色）。手機平台只截空狀態。動畫放慢 [_slow] 倍才截得到中途（`RealRun.step` 截圖前先等畫面
/// 畫完）：
///
///     dart run tool/real_run.dart -d macos --out build/real_run-panel integration_test/real_run/panel_run.dart
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the queue panel slides and the empty states line up', (
    tester,
  ) async {
    final run = await RealRun.launch(tester);
    final mac = defaultTargetPlatform == TargetPlatform.macOS;

    Future<void> wait(Duration duration) async {
      final until = DateTime.now().add(duration);
      while (DateTime.now().isBefore(until)) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
      }
    }

    /// 放慢動畫做 [act]，截一張動畫中途的，再恢復速度等它跑完，截結束那張。
    Future<void> slowly(String name, Future<void> Function() act) async {
      timeDilation = _slow;
      await act();
      // 520ms × 30 ≈ 15.6 秒；等 1 秒，`step` 自己再等 0.8 秒，約在時間的
      // 12%：morph 前段走得快，位移約在一半。
      await wait(const Duration(seconds: 1));
      await run.step('$name-mid');
      timeDilation = 1;
      await wait(const Duration(seconds: 1));
      await run.step(name);
    }

    Future<void> tapButton() =>
        tester.tap(find.byKey(const Key('queue-button')));
    Future<void> escape() => tester.sendKeyEvent(LogicalKeyboardKey.escape);

    Future<void> brightness(Brightness value) async {
      binding.platformDispatcher.platformBrightnessTestValue = value;
      await wait(const Duration(milliseconds: 500));
    }

    Future<void> empties(String width) async {
      for (final b in [Brightness.light, Brightness.dark]) {
        await brightness(b);
        await openDestination(tester, Destination.library);
        await run.step('$width-library-${b.name}');
      }
      await brightness(Brightness.light);
      await openDestination(tester, Destination.home);
    }

    if (mac) {
      final top = find.byType(TrackRow);
      await run.waitFor(top, timeout: const Duration(seconds: 30));
      await tester.tap(top.first);
      await run.waitForStatus(PlaybackStatus.playing);
      await run.system('resize-wide', 'resize', ['1280x800']);
      await wait(const Duration(seconds: 1));
      expect(find.byType(QueuePanel), findsOneWidget);
      await slowly('wide-hide', tapButton);
      expect(find.byType(QueuePanel), findsNothing);
      await slowly('wide-show', tapButton);
      expect(find.byType(QueuePanel), findsOneWidget);
      await empties('wide');

      await run.system('resize-medium', 'resize', ['960x720']);
      await wait(const Duration(seconds: 1));
      await slowly('medium-show', tapButton);
      expect(find.byType(QueuePanel), findsOneWidget);
      await slowly('medium-hide', escape);
      expect(find.byType(QueuePanel), findsNothing);
      await empties('medium');
    } else {
      await empties('narrow');
    }
    binding.platformDispatcher.clearPlatformBrightnessTestValue();
  });
}

/// 截動畫中途時放慢的倍數。
const double _slow = 30;
