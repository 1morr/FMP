import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'temporary_app.dart';

/// 票 074：用上一版寫下的資料打開（先在上一版跑
/// `docs/evidence/074/old_seed_run.dart.txt`），開資料庫前再塞一筆讀不懂的
/// 臨時播放資料。佇列、進度、設定都還在。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a save of the previous version opens, dropping only the '
      'temporary data it cannot read', (tester) async {
    final app = await TemporaryApp.open(
      tester,
      fresh: false,
      beforeOpen: () => tester.runAsync(() async {
        final database = AppDatabase.open(
          await databaseFile(await appDataDirectory()),
        );
        final store = SettingsStore(database);
        await store.write('playback.temporaryPlay', '{"broken');
        await store.write('playback.temporaryPlayPositionMs', '999');
        await database.close();
      }),
    );
    final [a, b, c, _] = TemporaryApp.songs;

    expect(app.upNext, [b, c]);
    expect(app.playback!.track.title, a);
    expect(app.playback!.status, PlaybackStatus.paused);
    expect(
      (app.playback!.position.inSeconds - 102).abs(),
      lessThanOrEqualTo(5),
    );
    expect(app.container.read(temporaryPlayProvider), isNull);
    expect(app.container.read(themeModeProvider), ThemeMode.dark);
    await openQueue(tester);
    await app.run.wait(const Duration(seconds: 1));
    await app.run.step('old-data');
  });
}
