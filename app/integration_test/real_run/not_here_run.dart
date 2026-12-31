import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/mix/mix.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/home/chart_shelf.dart';
import 'package:fmp/ui/home/mix_card.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/ui/playlist/recommended_section.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'driver.dart';
import 'fake_bilibili.dart';

/// 在 YouTube Music 不提供的地方打開 App（ISSUES 80）：影片榜不出現、選 YouTube 與
/// 打開那張榜時寫為什麼、推薦歌單換成官方頻道列的、播得出聲。再看整張榜的說明與
/// 「無法播放」（ISSUES 81、82）。只能用假的音源：
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/not_here_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a place without YouTube Music', (tester) async {
    FakeBilibili.youtubeMusic = false;
    final run = await RealRun.launch(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    ChartsState charts() => container.read(chartsProvider);
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 160 && !done(); i++) {
        await run.wait(const Duration(milliseconds: 250));
      }
      expect(done(), isTrue);
    }

    await until(
      () => !charts().starting && charts().charts.every((c) => !c.loading),
    );
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    if (mac) await run.system('resize', 'resize', ['1280x800']);
    await run.wait(const Duration(seconds: 1));

    final videos = charts().charts.singleWhere((c) => c.notHere);
    // ignore: avoid_print -- 量到的留在實跑的輸出裡。
    print(
      '[not here] ${videos.ref}; the others: '
      '${[for (final c in charts().charts)
        if (!c.notHere) '${c.ref.pluginId}/${c.ref.chartId}']}',
    );
    String titleOf(SourceChart c) =>
        c.declaration.title(t.$meta.locale.languageTag);
    final why = t.home.notHere(services: videos.declaration.service!);
    final said = find.text(why);
    // 螢幕矮時首頁的那句在畫面外，要捲過去。
    final saidBelow = find.text(why, skipOffstage: false);
    final page = find.byType(PlaylistView);
    Finder onPage(Finder f) => find.descendant(of: page, matching: f);
    Future<void> chip(String label) async {
      final at = find.widgetWithText(FilterChipButton, label).last;
      // 桌面的按鈕都在畫面上；捲了反而被頂列蓋住。
      if (!mac) {
        await Scrollable.of(
          tester.element(at),
          axis: Axis.horizontal,
        ).position.ensureVisible(tester.renderObject(at));
      }
      await tester.pump();
      await tester.tap(at);
      await run.wait(const Duration(seconds: 1));
    }

    expect(
      find.byWidgetPredicate(
        (w) => w is ChartCard && w.source?.ref == videos.ref,
      ),
      findsNothing,
    );
    expect(find.textContaining(titleOf(videos)), findsNothing);
    expect(saidBelow, findsNothing);
    await run.step('home');

    await tester.tap(find.widgetWithText(FilterChipButton, 'YouTube').first);
    await run.wait(const Duration(seconds: 1));
    expect(saidBelow, findsOneWidget);
    expect(find.text(t.search.error.retry, skipOffstage: false), findsNothing);
    // 隨心聽照樣有歌：別張榜與官方頻道的歌單。
    final mix = container.read(mixCardProvider(videos.ref.pluginId))!.tracks;
    expect(mix, isNotEmpty);
    expect(mix.every((s) => s.ref.pluginId == videos.ref.pluginId), isTrue);
    expect(find.byType(MixCardView), findsOneWidget);
    await Scrollable.ensureVisible(tester.element(saidBelow), alignment: .4);
    await run.wait(const Duration(milliseconds: 500));
    expect(said, findsOneWidget);
    await run.step('home-youtube');

    // 整張榜：說明在標題下；換到不提供的那張，寫為什麼。
    final fresh = find.descendant(
      of: find.byType(ChartCard),
      matching: find.text(
        titleOf(
          charts().charts.firstWhere(
            (c) => c.ref.pluginId == videos.ref.pluginId && !c.notHere,
          ),
        ),
      ),
    );
    await tester.tap(fresh.first);
    await run.wait(const Duration(seconds: 1));
    await run.step('new-this-week');
    await chip(titleOf(videos));
    expect(onPage(said), findsOneWidget);
    expect(onPage(find.text(t.search.error.retry)), findsNothing);
    await run.step('chart-not-here');
    await tester.tap(find.byTooltip(t.playlist.back));
    await run.wait(const Duration(seconds: 1));

    // 推薦歌單是官方頻道列的，讀得到、播得出聲。
    final official = container
        .read(recommendationsProvider)
        .only(videos.ref.pluginId)
        .interleaved;
    expect(official.first.ref.playlistId, startsWith('RDCLAK'));
    final card = find.byType(PlaylistCard).first;
    await Scrollable.ensureVisible(tester.element(card), alignment: .3);
    await run.wait(const Duration(milliseconds: 500));
    await tester.tap(
      find.descendant(of: card, matching: find.text(official.first.title)),
    );
    await run.waitFor(onPage(find.text(t.playlist.playAll)));
    await run.wait(const Duration(seconds: 1));
    await tester.tap(onPage(find.text(t.playlist.playAll)));
    await run.waitForStatus(PlaybackStatus.playing);
    await run.step('official-playing');
    await container.read(playbackProvider.notifier).pause();
    await tester.tap(find.byTooltip(t.playlist.back));
    await run.wait(const Duration(seconds: 1));

    // 「無法播放」：滑鼠停上去寫原因。
    final every = find
        .widgetWithText(FilterChipButton, t.search.all, skipOffstage: false)
        .first;
    await Scrollable.ensureVisible(tester.element(every), alignment: .5);
    await run.wait(const Duration(milliseconds: 500));
    await tester.tap(every);
    await run.wait(const Duration(seconds: 1));
    final locked = charts().charts.firstWhere(
      (c) => c.chart?.tracks.any((s) => s.access != null) ?? false,
    );
    final title = find
        .descendant(
          of: find.byType(ChartCard, skipOffstage: false),
          matching: find.text(titleOf(locked), skipOffstage: false),
          skipOffstage: false,
        )
        .first;
    await Scrollable.ensureVisible(tester.element(title), alignment: .5);
    await run.wait(const Duration(milliseconds: 500));
    await tester.tap(title);
    await run.waitFor(page);
    await run.wait(const Duration(seconds: 1));
    final badge = onPage(find.text(t.playlist.access.unavailable));
    await tester.scrollUntilVisible(
      badge,
      120,
      scrollable: onPage(
        find.byWidgetPredicate(
          (w) => w is Scrollable && w.axis == Axis.vertical,
        ),
      ).first,
    );
    await run.wait(const Duration(milliseconds: 500));
    // 捲到剛看得到時還壓在播放列底下。
    await Scrollable.ensureVisible(tester.element(badge.first), alignment: .5);
    await run.wait(const Duration(milliseconds: 500));
    if (mac) {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(badge.first));
      await run.wait(const Duration(seconds: 1));
      final name = locked.manifest.name;
      expect(
        find.text(t.playlist.access.unavailableReason(source: name)),
        findsOneWidget,
      );
      await run.step('unplayable-why');
      await mouse.removePointer();
    } else {
      await run.step('unplayable');
    }
    await tester.tap(find.byTooltip(t.playlist.back));
    await run.wait(const Duration(seconds: 1));

    // 換到有提供的地方，再問就回來。
    FakeBilibili.youtubeMusic = true;
    await container.read(chartsProvider.notifier).refresh();
    expect(charts().charts.any((c) => c.notHere), isFalse);
    expect(charts().find(videos.ref)!.chart, isNotNull);
    await run.step('offered-again');
  });
}
