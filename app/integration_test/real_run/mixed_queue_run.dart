import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/search/search.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';
import 'persist_run.dart' show expectFileName;

/// 三個音源的歌排在同一個佇列（各兩首、交錯），自己播完輪流接下去；播到一半關掉，後半用
/// `restore_run.dart` 重開。用假的音源（要 `--fake`），兩段連著跑：
///
///     dart run tool/device_lock.dart -- bash -c 'dart run tool/real_run.dart -d macos --fake --out <暫存目錄>/mixed integration_test/real_run/mixed_queue_run.dart && dart run tool/real_run.dart -d macos --fake --out <暫存目錄>/restore integration_test/real_run/restore_run.dart'
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a queue of every source plays in turn and is saved', (
    tester,
  ) async {
    final run = await RealRun.launch(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    Finder until(bool Function() condition) =>
        find.byWidgetPredicate((w) => w is MaterialApp && condition());

    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(
      until(() {
        final sources = container.read(searchProvider)?.sources ?? const [];
        return sources.length == 3 && sources.every((s) => s.tracks.isNotEmpty);
      }),
    );
    final sources = container.read(searchProvider)!.sources;
    expect(
      {for (final source in sources) source.manifest.id},
      {'bilibili', 'netease', 'youtube'},
    );
    final tracks = [
      for (final i in [0, 1])
        for (final source in sources) source.tracks[i],
    ];
    await container.read(queueProvider.notifier).add(tracks);

    PlaybackState? playing() => container.read(playbackProvider);
    Future<void> reaches(int index, Duration position) => run.waitFor(
      until(
        () =>
            playing()?.track == tracks[index] &&
            playing()?.status == PlaybackStatus.playing &&
            playing()!.position >= position,
      ),
    );
    final heard = <String>[];
    container.listen(playbackProvider, (_, now) {
      final id = now?.track.ref.pluginId;
      if (now?.status == PlaybackStatus.playing &&
          (heard.isEmpty || heard.last != id)) {
        heard.add(id!);
      }
    });
    final player = container.read(playbackProvider.notifier);
    for (var i = 0; i < tracks.length - 1; i++) {
      await reaches(i, const Duration(seconds: 1));
      await player.seek(playing()!.duration! - const Duration(seconds: 3));
    }
    final last = tracks.length - 1;
    await reaches(last, const Duration(seconds: 1));
    await player.seek(const Duration(minutes: 1));
    await reaches(last, const Duration(seconds: 63));
    expect(container.read(playbackFailureProvider), isNull);
    // ignore: avoid_print -- 留在實跑的輸出裡。
    print('[mixed] heard ${heard.join(' → ')}');
    expect(heard, [for (final track in tracks) track.ref.pluginId]);
    await openQueue(tester);
    await run.step('queue');

    final position = playing()!.position;
    await tester.runAsync(() async {
      File(
        '${(await appDataDirectory()).path}/$expectFileName',
      ).writeAsStringSync(
        jsonEncode({
          'titles': [for (final track in tracks) track.title],
          'current': tracks[last].title,
          'atLeastMs':
              (position - QueueSaver.positionStep - const Duration(seconds: 1))
                  .inMilliseconds,
          'atMostMs': position.inMilliseconds,
        }),
      );
    });
  });
}
