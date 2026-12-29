import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/playback/playback.dart';
import 'package:integration_test/integration_test.dart';

import '../acceptance/world.dart';
import 'network_app.dart';

/// 決定 0155：接在 `network_run.dart` 之後，沒有網路時重開 App、按播放；再真的
/// 斷 5 分鐘；再等過 10 分鐘（時鐘往前撥）。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('starting without a network', (tester) async {
    final app = await NetworkApp.open(tester, fresh: false);
    final run = app.run;
    app.world.disconnect(Outage.refused);
    var at = app.playback.position;
    expect(app.playback.status, PlaybackStatus.paused);
    expect(at, greaterThan(const Duration(seconds: 4)));
    await tester.tap(find.byTooltip(t.nowPlaying.play).first);
    await run.waitForStatus(PlaybackStatus.waitingForNetwork);
    expect(app.playback.position, at);
    await run.step('restarted-without-network');
    await app.backWithin5s(at, 'went on after a restart');

    at = await app.runDry();
    final before = app.world.requests.length;
    await run.wait(const Duration(minutes: 5));
    expect(app.playback.status, PlaybackStatus.waitingForNetwork);
    expect(app.playback.position, at);
    app.say(
      'waited 5 minutes: ${app.world.requests.length - before} requests to the '
      'source, ${app.world.checks} handshakes so far',
    );
    await app.backWithin5s(at, 'went on after 5 minutes');

    at = await app.runDry();
    app.world.skew += const Duration(minutes: 10);
    await run.waitForStatus(PlaybackStatus.paused);
    expect(app.playback.position, at);
    app.world.reconnect();
    await run.wait(const Duration(seconds: 6));
    expect(app.playback.status, PlaybackStatus.paused);
    await run.step('paused-after-10-minutes');
  }, timeout: const Timeout(Duration(minutes: 9)));
}
