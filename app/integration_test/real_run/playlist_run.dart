import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'driver.dart';

/// 推薦歌單（票 087）：首頁那一排、打開每個音源的第一張、整張播、返回。每個音源只
/// 開一張、播到第一首出聲就停；前三張裡挑有歌播得了的，都沒有就開第一張。`--fake` 用假的音源；不加是真的，匿名連線，省著跑。
/// 真的 YouTube 截圖看得出地區，不能公開。
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/playlist_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('recommended playlists open whole and play', (tester) async {
    final run = await RealRun.launch(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    await run.waitFor(find.text(t.playlist.recommended));
    // 音源各自抓，有快有慢。
    bool allIn() => container
        .read(recommendationsProvider)
        .sources
        .every((s) => s.recommended != null);
    for (var i = 0; i < 40 && !allIn(); i++) {
      await run.wait(const Duration(milliseconds: 500));
    }
    expect(allIn(), isTrue);
    await run.wait(const Duration(seconds: 2));
    await run.step('home');

    for (final source in container.read(recommendationsProvider).sources) {
      final playlist = await _playable(
        run,
        container,
        source.recommended!.playlists,
      );
      final id = playlist.ref.pluginId;
      final card = find.byWidgetPredicate(
        (w) => w is CoverCard && w.source == playlist.ref,
      );
      final title = find.descendant(
        of: card,
        matching: find.text(playlist.title),
      );
      // 看得到就不捲：捲了會貼到頂列底下。
      if (title.hitTestable().evaluate().isEmpty) {
        await tester.ensureVisible(card);
        await run.wait(const Duration(milliseconds: 500));
      }
      await tester.tap(title);
      await run.waitFor(find.byType(PlaylistView));
      await run.waitFor(find.byType(TrackRow));
      await run.step('$id-open');
      final opened = container.read(remotePlaylistProvider(playlist.ref));
      if (opened.atEnd && opened.tracks.every((t) => t.access != null)) {
        // ignore: avoid_print
        print('[playlist] $id: nothing in it can be played now');
        await tester.tap(find.byTooltip(t.playlist.back));
        await run.wait(const Duration(seconds: 1));
        continue;
      }

      await tester.tap(find.text(t.playlist.playAll).hitTestable());
      // 真的推薦歌單常有要會員的歌，連續三首播不了就停（brief〈播放〉）：再按下一首。
      PlaybackStatus? status() => container.read(playbackProvider)?.status;
      var stops = 0;
      for (var i = 0; i < 180 && status() != PlaybackStatus.playing; i++) {
        await run.wait(const Duration(milliseconds: 500));
        final failure = container.read(playbackFailureProvider);
        if (status() == PlaybackStatus.failed &&
            failure?.outcome == FailureOutcome.stopped &&
            stops < 4) {
          stops++;
          await container.read(queueProvider.notifier).next();
        }
      }
      // ignore: avoid_print
      print('[playlist] $id: stopped on unplayable songs $stops times');
      // 沒登入時整段都要會員也有（2026-12-30 遇過連續 15 首）：記下來，照樣看讀到的。
      if (stops < 4) expect(status(), PlaybackStatus.playing);
      final state = container.listen(
        remotePlaylistProvider(playlist.ref),
        (_, _) {},
      );
      for (var i = 0; i < 60 && !state.read().atEnd; i++) {
        await run.wait(const Duration(milliseconds: 500));
      }
      await run.wait(const Duration(seconds: 1));
      final read = state.read();
      final queued = container.read(queueProvider).entries.length;
      int needs(TrackAccess access) =>
          read.tracks.where((t) => t.access == access).length;
      // ignore: avoid_print -- 讀到幾首留在實跑的輸出裡。
      print(
        '[playlist] $id: stated ${read.playlist?.trackCount}, '
        'read ${read.tracks.length}, unavailable ${read.unavailableCount}, '
        'membership ${needs(TrackAccess.membership)}, '
        'purchase ${needs(TrackAccess.purchase)}, '
        'unavailable to us ${needs(TrackAccess.unavailable)}, '
        'queued $queued',
      );
      expect(read.atEnd, isTrue);
      expect(read.isIncomplete, isFalse);
      expect(queued, read.tracks.where((t) => t.access == null).length);
      await run.step('$id-playing');
      await container.read(playbackProvider.notifier).pause();
      state.close();
      await tester.tap(find.byTooltip(t.playlist.back));
      await run.wait(const Duration(seconds: 1));
      expect(find.byType(PlaylistView), findsNothing);
    }
    await run.step('back-home');
  });
}

/// 前三張裡第一張有歌播得了的；都沒有就第一張。一張只讀第一頁，中間隔開。
Future<RemotePlaylist> _playable(
  RealRun run,
  ProviderContainer container,
  List<RemotePlaylist> playlists,
) async {
  for (final playlist in playlists.take(3)) {
    final state = container.listen(
      remotePlaylistProvider(playlist.ref),
      (_, _) {},
    );
    for (var i = 0; i < 60 && state.read().loading; i++) {
      await run.wait(const Duration(milliseconds: 500));
    }
    final read = state.read();
    final playable = read.tracks.where((t) => t.access == null).length;
    state.close();
    // ignore: avoid_print
    print(
      '[playlist] ${playlist.ref.pluginId}: '
      '$playable of the first ${read.tracks.length} can be played',
    );
    if (playable > 0) return playlist;
    if (read.error != null) break;
    await run.wait(const Duration(seconds: 5));
  }
  return playlists.first;
}
