import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/volume.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// ISSUES 93–95（決定 0178），桌面：播放頁右上角的佇列鈕、臨時播放的「＋」與 ✓、
/// 往左展開的音量滑桿，每一步都手點或移滑鼠，看佇列、聲音與畫面。
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/player_buttons_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the player page buttons', (tester) async {
    final run = await RealRun.launch(tester);
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    await run.system('resize', 'resize', ['1280x800']);
    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(find.byTooltip(t.queue.more));
    await tester.tap(find.byTooltip(t.queue.more).at(1));
    await run.waitFor(find.text(t.queue.actions.addToQueue));
    await run.wait(const Duration(seconds: 1));
    await tester.tap(find.text(t.queue.actions.addToQueue));
    await run.waitForStatus(PlaybackStatus.playing);
    await playSearchResult(tester, searchResultAt(0));
    await run.wait(const Duration(seconds: 1));
    await run.waitForStatus(PlaybackStatus.playing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    final playing = container.read(playbackProvider)!.track;
    List<String> queue() => [
      for (final e in container.read(queueProvider).entries)
        e.track.ref.trackId,
    ];
    final original = queue();
    expect(original, hasLength(1));
    void stillPlaying() {
      final now = container.read(playbackProvider)!;
      expect(now.track, playing);
      expect(now.status, PlaybackStatus.playing);
      expect(container.read(temporaryPlayProvider), isNotNull);
    }

    // 94：先在右側面板按一輪，再到播放頁按一輪。
    final keep = find.byKey(const Key('keep-track')).hitTestable();
    Future<void> pressKeep(String name, {required bool added}) async {
      await tester.tap(keep);
      await run.wait(const Duration(milliseconds: 600));
      expect(queue(), [...original, if (added) playing.ref.trackId]);
      expect(
        find.byTooltip(added ? t.queue.remove : t.queue.actions.addToQueue),
        findsWidgets,
      );
      stillPlaying();
      await run.step(name);
    }

    await openQueue(tester);
    await run.waitFor(keep);
    await pressKeep('panel-kept', added: true);
    await pressKeep('panel-taken-out', added: false);
    await tester.tap(find.byKey(const Key('transport-open')));
    await run.waitFor(find.byType(PlayerPage));
    await run.wait(const Duration(seconds: 1));
    await pressKeep('player-kept', added: true);
    await pressKeep('player-taken-out', added: false);

    // 93：關掉再打開右欄。
    final toggle = find.byKey(const Key('player-queue-toggle'));
    final column = find.descendant(
      of: find.byType(PlayerPage),
      matching: find.byType(UpNext),
    );
    await tester.tap(toggle);
    await run.wait(const Duration(seconds: 1));
    expect(column, findsNothing);
    await run.step('queue-off');
    await tester.tap(toggle);
    await run.wait(const Duration(seconds: 1));
    expect(column, findsOneWidget);

    // 95：三種大小、深淺色；從喇叭慢慢移到滑桿最左邊，拖一下。
    final speaker = find.byKey(const Key('volume-button')).hitTestable();
    final slider = find.byKey(const Key('volume-slider'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(5, 300));
    for (final size in ['1280x800', '720x560', '2560x1440']) {
      await run.system('resize-$size', 'resize', [size]);
      await run.wait(const Duration(seconds: 1));
      for (final mode in [ThemeMode.dark, ThemeMode.light]) {
        await container.read(themeModeProvider.notifier).set(mode);
        await run.wait(const Duration(seconds: 1));
        final from = tester.getCenter(speaker);
        await mouse.moveTo(from);
        await run.wait(const Duration(milliseconds: 500));
        final box = tester.getRect(slider);
        for (var x = from.dx; x > box.left + 2; x -= 4) {
          await mouse.moveTo(Offset(x, from.dy));
          await run.wait(const Duration(milliseconds: 16));
          expect(slider.hitTestable(), findsOneWidget);
        }
        await mouse.down(box.center);
        await run.wait(const Duration(milliseconds: 100));
        await mouse.up();
        expect(container.read(volumeProvider).level, closeTo(.5, .03));
        await run.step('volume-$size-${mode.name}');
        await mouse.moveTo(const Offset(5, 300));
        await run.wait(const Duration(milliseconds: 600));
        expect(slider, findsNothing);
      }
    }
    stillPlaying();
    await mouse.removePointer();
    await run.system('resize-back', 'resize', ['1280x800']);
  });
}
