import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/mix/mix.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/chart_shelf.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'driver.dart';

/// 隨心聽（票 088）：剛裝好就有大卡，按播放從它開始、播完接下一首、換一首聲音跟著換、
/// 快播完時補歌、按別的歌再回來、只看一個音源。停在播到一半，接著跑
/// `mix_restart_run.dart`。不加 `--fake` 是真的音源，匿名連線：只播一首、換一次。
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/mix_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const fake = bool.fromEnvironment('FMP_REAL_RUN_FAKE');

  testWidgets('something to listen to, on and on', (tester) async {
    final run = await RealRun.launch(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    final play = find.byTooltip(t.home.mix.play);
    final skip = find.byTooltip(t.home.mix.skip);
    List<Track> card([String? source]) =>
        container.read(mixCardProvider(source))!.tracks;
    PlaybackState? now() => container.read(playbackProvider);
    int ahead() {
      final queue = container.read(queueProvider);
      return queue.entries.length - 1 - queue.currentIndex!;
    }

    // ignore: avoid_print -- 量到的留在實跑的輸出裡。
    void say(String text) => print('[mix] $text');

    await run.waitFor(play);
    for (var i = 0; i < 120; i++) {
      final charts = container.read(chartsProvider).charts;
      if (charts.isNotEmpty && charts.every((c) => !c.loading)) break;
      await run.wait(const Duration(milliseconds: 250));
    }
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    if (mac) await run.system('resize', 'resize', ['1440x810']);
    await run.wait(const Duration(seconds: 2));
    await run.step('home');

    // 從大卡上那首開始，真的出聲。
    final first = card().first;
    await tester.tap(play);
    await run.waitForStatus(PlaybackStatus.playing);
    expect(now()!.track, first);
    expect(container.read(playingSourceProvider), const Mix(null));
    final queued = container.read(queueProvider).entries;
    say(
      'playing the song on the card; ${queued.length} queued from '
      '${queued.map((e) => e.track.ref.pluginId).toSet().length} sources, '
      '${queued.where((e) => e.track.access != null).length} locked',
    );
    await run.step('playing');

    // 換一首：聲音也換，封面飛走。
    final second = card()[1];
    if (mac && fake) {
      await run.slowly('skip', () => tester.tap(skip), slow: 10);
    } else {
      await tester.tap(skip);
    }
    await run.waitForStatus(PlaybackStatus.playing);
    expect(now()!.track, second);
    say('skipped: the next song sounds');
    await run.step('skipped');
    if (!fake) {
      await container.read(playbackProvider.notifier).pause();
      return;
    }

    // 自然播完接下一首。
    final third = card()[1];
    await container
        .read(playbackProvider.notifier)
        .seek(now()!.effectiveDuration! - const Duration(seconds: 3));
    for (var i = 0; i < 80 && now()!.track != third; i++) {
      await run.wait(const Duration(milliseconds: 250));
    }
    await run.waitForStatus(PlaybackStatus.playing);
    expect(now()!.track, third);
    say('played to the end: the next song followed');

    // 一直往下，後面永遠有歌。
    for (var i = 0; i < 25; i++) {
      await container.read(queueProvider.notifier).next();
      await run.wait(const Duration(milliseconds: 100));
      expect(ahead(), greaterThanOrEqualTo(5));
    }
    await run.waitForStatus(PlaybackStatus.playing);
    final all = container.read(queueProvider).entries;
    say(
      '25 songs later: ${all.length} queued, '
      '${all.map((e) => e.track.ref).toSet().length} different, '
      '${ahead()} still to come',
    );

    // 按別的歌：播它；再按大卡就接著隨心聽，佇列沒有重排。
    final page = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(HomePage),
                matching: find.byWidgetPredicate(
                  (w) => w is Scrollable && w.axis == Axis.vertical,
                ),
              )
              .first,
        )
        .position;
    page.jumpTo(300);
    await run.wait(const Duration(milliseconds: 500));
    final row = find
        .descendant(of: find.byType(ChartCard), matching: find.byType(TrackRow))
        .first;
    await Scrollable.ensureVisible(tester.element(row), alignment: .5);
    await run.wait(const Duration(milliseconds: 500));
    await tester.tap(row);
    await run.waitForStatus(PlaybackStatus.playing);
    expect(container.read(playingSourceProvider), isNull);
    page.jumpTo(0);
    await run.wait(const Duration(milliseconds: 500));
    await run.step('another-song');
    await tester.tap(play);
    await run.waitForStatus(PlaybackStatus.playing);
    expect(container.read(playingSourceProvider), const Mix(null));
    expect(container.read(queueProvider).entries, hasLength(all.length));
    say('another song, then back to the mix without a new queue');

    // 自己加 12 首、聽到它們：大卡還在，再按就回到隨心聽。
    final chart = container.read(chartsProvider).charts.first.chart!;
    final end = container.read(queueProvider).entries.length;
    await container
        .read(queueProvider.notifier)
        .add(chart.tracks.take(12).toList());
    await container.read(queueProvider.notifier).playAt(end + 1);
    await run.waitForStatus(PlaybackStatus.playing);
    await run.wait(const Duration(seconds: 1));
    expect(container.read(playingSourceProvider), isNull);
    expect(card(), isNotEmpty);
    expect(play, findsOneWidget);
    await run.step('own-songs');
    await tester.tap(play);
    await run.waitForStatus(PlaybackStatus.playing);
    expect(container.read(playingSourceProvider), const Mix(null));
    say('own songs: the card stays, and play goes on with the mix');

    // 只看 YouTube：大卡只有它的歌，正在播的不停。
    final before = now()!.track;
    final chip = find.widgetWithText(FilterChipButton, 'YouTube').first;
    await tester.tap(chip);
    await run.wait(const Duration(seconds: 1));
    expect(now()!.track, before);
    expect(card('youtube').every((t) => t.ref.pluginId == 'youtube'), isTrue);
    await run.step('youtube');
    await tester.tap(find.widgetWithText(FilterChipButton, t.search.all).first);
    await run.wait(const Duration(seconds: 1));
    if (mac) {
      await run.system('narrow', 'resize', ['720x560']);
      await run.wait(const Duration(seconds: 1));
      await run.step('720x560');
    }
    await container.read(playbackProvider.notifier).pause();
    await run.wait(const Duration(seconds: 6));
    say('left at ${now()!.track.ref.logId}, ${ahead()} to come');
  });
}
