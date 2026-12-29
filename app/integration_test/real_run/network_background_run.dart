import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import 'network_app.dart';

/// 決定 0155：iOS 在背景等網路。沒有聲音時系統會凍結 App，所以先要一段背景時間，
/// 用完就停在暫停。模擬器不會凍結 App、也不收回背景時間（iOS 27.0，接不接除錯器
/// 都一樣，2026-12-29 等了 60 與 90 秒），所以這裡只看得到「在背景照樣停在原地
/// 等」；用完之後的暫停要在真的 iPhone 上看，跑到了會印出來。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('waiting in the background', (tester) async {
    final app = await NetworkApp.open(tester, fresh: true);
    await app.container.read(queueProvider.notifier).add([
      for (var i = 0; i < 3; i++) NetworkApp.track(i),
    ]);
    await app.sounding();
    final container = app.container;
    final at = await app.runDry();
    await app.run.system('background', 'background');

    // 在背景時不出幀，不能 pump；只看時鐘與狀態。
    final watch = Stopwatch()..start();
    var last = DateTime.now();
    var frozen = Duration.zero;
    Duration? pausedAfter;
    await tester.runAsync(() async {
      while (watch.elapsed < const Duration(seconds: 60)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final now = DateTime.now();
        final gap = now.difference(last);
        if (gap > frozen) frozen = gap;
        last = now;
        if (_status(container) == PlaybackStatus.paused) {
          pausedAfter ??= watch.elapsed;
        }
      }
    });
    app.say(
      'in the background (${WidgetsBinding.instance.lifecycleState}): paused '
      'after $pausedAfter, longest gap ${frozen.inMilliseconds} ms, '
      '${container.read(playbackProvider)}',
    );
    expect(container.read(playbackProvider)!.position, at);

    app.world.reconnect();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 6)),
    );
    // 停在暫停的不自己響；還在等的在背景接著播。
    expect(
      _status(container),
      pausedAfter == null ? PlaybackStatus.playing : PlaybackStatus.paused,
    );
  }, timeout: const Timeout(Duration(minutes: 4)));
}

PlaybackStatus? _status(ProviderContainer container) =>
    container.read(playbackProvider)?.status;
