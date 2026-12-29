import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import '../acceptance/world.dart';
import 'mac_sleep.dart';
import 'network_app.dart';

/// 決定 0155：整個 App 裡斷網、恢復、暫停、下一首、重試（手點畫面上的鈕）。最後
/// 停在暫停，接著跑 `network_restart_run.dart`（沒有網路時重開 App）。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('losing the network', (tester) async {
    final app = await NetworkApp.open(tester, fresh: true);
    final run = app.run;
    final queue = app.container.read(queueProvider.notifier);
    await queue.add([for (var i = 0; i < 3; i++) NetworkApp.track(i)]);
    await app.sounding();
    await run.step('playing');

    var at = await app.runDry();
    expect(app.waitingText, findsOneWidget);
    await run.step('waiting');
    final asked = app.world.requests.length;
    await run.wait(const Duration(seconds: 6));
    expect(app.world.requests.length, asked);
    expect(app.playback.position, at);
    expect(app.container.read(queueProvider).currentIndex, 0);
    expect(app.waitingText, findsOneWidget);
    await app.backWithin5s(at, 'went on by itself');
    await run.wait(const Duration(milliseconds: 500));
    expect(app.waitingText, findsNothing);
    await run.step('back');

    at = await app.runDry(Outage.silent);
    await tester.tap(find.byTooltip(t.nowPlaying.pause).first);
    await run.waitForStatus(PlaybackStatus.paused);
    app.world.reconnect();
    await run.wait(const Duration(seconds: 6));
    expect(app.playback.status, PlaybackStatus.paused);
    expect(app.waitingText, findsNothing);
    expect(app.playback.position, at);
    await run.step('paused-while-waiting');
    await tester.tap(find.byTooltip(t.nowPlaying.play).first);
    await app.sounding();
    expect(
      (app.playback.position - at).abs(),
      lessThan(const Duration(seconds: 3)),
    );

    // 睡眠兩小時：連線全斷、時鐘往前跳，醒來過一會兒才有網路。
    // 只送系統的通知，這台機器沒有真的睡。
    postMacSleep();
    app.world
      ..disconnect(Outage.silent)
      ..skew += const Duration(hours: 2);
    postMacWake();
    await app.until(
      () => app.playback.status == PlaybackStatus.waitingForNetwork,
      'waiting after waking up',
    );
    at = app.playback.position;
    await app.backWithin5s(at, 'went on after waking up');

    await app.runDry();
    await tester.tap(find.byTooltip(t.nowPlaying.next).first);
    await run.wait(const Duration(seconds: 1));
    expect(app.playback.track.title, '乙歌');
    app.say('pressed next while waiting: ${app.playback}');
    await app.until(
      () => app.playback.status == PlaybackStatus.waitingForNetwork,
      'the preload is played out',
    );
    app.say('the preload had ${app.playback.position}');
    await run.step('next-while-waiting');
    await app.backWithin5s(app.playback.position, 'the next one went on');

    // 只有這一首的網址壞了，停在它：重試從剛才的位置。
    await queue.playAt(2);
    await app.until(
      () => app.playback.position > const Duration(seconds: 4),
      'the last one plays',
    );
    final last = NetworkApp.songs[2].song..mainDown = true;
    await app.until(
      () => app.playback.status == PlaybackStatus.failed,
      'broken',
      timeout: const Duration(seconds: 90),
    );
    at = app.playback.position;
    expect(at, greaterThan(const Duration(seconds: 4)));
    await run.step('broken-url');
    last.mainDown = false;
    await tester.tap(find.text('重試').last); // 首頁的榜也有一顆。
    await app.sounding();
    app.say('retried from $at: ${app.playback}');
    expect(
      (app.playback.position - at).abs(),
      lessThan(const Duration(seconds: 3)),
    );
    await tester.tap(find.byTooltip(t.nowPlaying.pause).first);
    await run.waitForStatus(PlaybackStatus.paused);
    await run.step('left-paused');
    app.say('left at ${app.playback.position}');
  }, timeout: const Timeout(Duration(minutes: 8)));
}
