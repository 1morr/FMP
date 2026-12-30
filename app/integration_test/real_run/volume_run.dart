import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/volume.dart';
import 'package:integration_test/integration_test.dart';

import 'loudness.dart';
import 'temporary_app.dart';

/// 音量在真的 libmpv 上（決定 0149），只在 Windows 跑：滑桿的幾個位置、靜音、自己接到
/// 預載的下一首、有一首播不了、手動換歌之後，Windows 收到的大小都對。之後跑
/// `volume_restart_run.dart` 看重開。
///
///     dart run tool/real_run.dart -d windows integration_test/real_run/volume_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the volume holds through every change of track', (tester) async {
    final app = await TemporaryApp.open(
      tester,
      fresh: true,
      audio: quietTone(),
      // 丙歌的串流一律被拒絕。
      refuse: (url) => url.query.contains('cid=21'),
    );
    final [a, b, _, x] = TemporaryApp.songs;
    final volume = app.container.read(volumeProvider.notifier);
    final loudness = Loudness(app);
    await app.search();
    for (final i in [0, 1, 2, 3]) {
      await app.addToQueue(i);
    }
    await app.playing(a);
    for (final level in [1.0, .5, .1]) {
      await tester.runAsync(() => volume.setLevel(level));
      await loudness.expectLevel('${(level * 100).round()}%', Volume(level));
    }
    await tester.runAsync(volume.toggleMute);
    await loudness.expectLevel('muted', const Volume(.1, muted: true));
    await tester.runAsync(volume.toggleMute);
    await tester.runAsync(() => volume.setLevel(.5));
    await loudness.expectLevel('unmuted, 50%', const Volume(.5));
    await app.finishInto(b);
    await loudness.expectLevel('into the preloaded next', const Volume(.5));
    await tester.runAsync(app.container.read(queueProvider.notifier).next);
    await app.playing(x);
    await loudness.expectLevel('past a track that fails', const Volume(.5));
    await app.run.step('volume');
    await app.saved();
  });
}
