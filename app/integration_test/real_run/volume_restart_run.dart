import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/playback/volume.dart';
import 'package:integration_test/integration_test.dart';

import 'loudness.dart';
import 'temporary_app.dart';

/// 接著 `volume_run.dart` 留下的資料開，就是重開 App：音量還是 50%，第一聲就是。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the volume is still there after a restart', (tester) async {
    final app = await TemporaryApp.open(
      tester,
      fresh: false,
      audio: quietTone(),
    );
    expect(app.container.read(volumeProvider), const Volume(.5));
    await tester.tap(find.byTooltip(t.nowPlaying.play).first);
    await app.playing(TemporaryApp.songs[3]);
    await Loudness(app).expectLevel('restarted', const Volume(.5));
  });
}
