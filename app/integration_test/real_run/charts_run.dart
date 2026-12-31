import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/chart_shelf.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';
import 'fake_bilibili.dart';

/// 新的首頁（票 086）：捷徑、榜卡、今日熱門整份播、整張榜換榜與重新整理、返回時的
/// 位置；`--fake` 時再看斷網、恢復，和常播的榜排進捷徑（接著跑
/// `charts_restart_run.dart`）。不加 `--fake` 是真的音源，匿名連線：每張榜只在開 App
/// 時抓一次，只播一首。
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/charts_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const fake = bool.fromEnvironment('FMP_REAL_RUN_FAKE');

  testWidgets('home, whole charts and today’s hits', (tester) async {
    final run = await RealRun.launch(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    ChartsState charts() => container.read(chartsProvider);
    Future<void> until(bool Function() done, {int seconds = 40}) async {
      for (var i = 0; i < seconds * 4 && !done(); i++) {
        await run.wait(const Duration(milliseconds: 250));
      }
      expect(done(), isTrue);
    }

    await until(
      () => !charts().starting && charts().charts.every((c) => !c.loading),
    );
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      await run.system('resize', 'resize', ['1280x800']);
    }
    await run.wait(const Duration(seconds: 2));
    for (final c in charts().charts) {
      final tracks = c.chart?.tracks ?? const <Track>[];
      // ignore: avoid_print -- 抓到幾首留在實跑的輸出裡。
      print(
        '[charts] ${c.ref.pluginId}/${c.ref.chartId}: ${tracks.length} songs, '
        '${tracks.where((t) => t.access == null).length} playable, '
        '${tracks.where((t) => t.coverUrl == null).length} without a cover'
        '${c.error == null ? '' : ', ${c.error.runtimeType}'}',
      );
    }
    await run.step('home');
    expect(charts().charts.every((c) => c.chart != null), isTrue);

    final page = find.byType(PlaylistView);
    Finder onPage(Finder f) => find.descendant(of: page, matching: f);
    Finder tile(String title) => find.ancestor(
      of: find.text(title),
      matching: find.byType(ShortcutTile),
    );
    Future<void> back() async {
      await tester.tap(find.byTooltip(t.playlist.back));
      await run.wait(const Duration(seconds: 1));
      expect(page, findsNothing);
    }

    // 今日熱門：混好的一份，整份播，第一首出聲。
    await tester.tap(tile(t.home.today));
    await run.waitFor(onPage(find.byType(TrackRow)));
    await run.step('today');
    await tester.tap(onPage(find.text(t.playlist.playAll)));
    await run.waitForStatus(PlaybackStatus.playing);
    final queued = container.read(queueProvider).entries;
    // ignore: avoid_print
    print(
      '[charts] today: ${queued.length} queued from '
      '${queued.map((e) => e.track.ref.pluginId).toSet().length} sources',
    );
    expect(queued.length, 100);
    expect(queued.every((e) => e.track.access == null), isTrue);
    await run.step('today-playing');
    await container.read(playbackProvider.notifier).pause();
    await back();

    // 往下捲，從榜卡打開整張榜；返回停在原來的位置。
    final list = find
        .descendant(
          of: find.byType(HomePage),
          matching: find.byWidgetPredicate(
            (w) => w is Scrollable && w.axis == Axis.vertical,
          ),
        )
        .first;
    final position = tester.state<ScrollableState>(list).position;
    position.jumpTo(position.maxScrollExtent);
    await run.wait(const Duration(milliseconds: 500));
    final sources = {for (final c in charts().charts) c.ref.pluginId};
    for (final id in sources) {
      final of = charts().charts.where((c) => c.ref.pluginId == id).toList();
      final card = find.byWidgetPredicate(
        (w) => w is ChartCard && w.source?.ref == of.first.ref,
      );
      final title = find
          .descendant(
            of: card,
            matching: find.text(
              of.first.declaration.title(t.$meta.locale.languageTag),
            ),
          )
          .first;
      revealInPage(tester.element(title));
      await run.wait(const Duration(milliseconds: 400));
      final at = position.pixels;
      expect(at, greaterThan(0));
      await run.slowly('$id-open', () => tester.tap(title), slow: 12);
      expect(page, findsOneWidget);
      if (of.length > 1) {
        await tester.tap(
          onPage(
            find.widgetWithText(
              FilterChipButton,
              of.last.declaration.title(t.$meta.locale.languageTag),
            ),
          ),
          warnIfMissed: false,
        );
        await run.wait(const Duration(seconds: 1));
        await run.step('$id-switched');
      }
      await back();
      expect(position.pixels, at);
    }
    await run.step('back-home');
    if (!fake) return;

    // 常播的榜排進捷徑：播三次最後一張，下次打開首頁就在第二格。
    final often = charts().charts.last;
    for (var i = 0; i < 3; i++) {
      container.read(listPlaysProvider.notifier).record(often.ref, title: '');
    }
    await openDestination(tester, Destination.library);
    await openDestination(tester, Destination.home);
    final second = tester.widget<ShortcutTile>(find.byType(ShortcutTile).at(1));
    expect(
      second.title,
      endsWith(often.declaration.title(t.$meta.locale.languageTag)),
    );
    await run.step('often-played');

    // 斷網：榜留著，旁邊一行字；網路回來自己消失。
    FakeBilibili.offline = true;
    await container.read(chartsProvider.notifier).refresh();
    // 螢幕矮時排行榜那行字在畫面外，要捲過去。
    final offline = find.text(t.home.offline, skipOffstage: false);
    await run.waitFor(offline);
    await Scrollable.ensureVisible(tester.element(offline), alignment: .4);
    await run.wait(const Duration(milliseconds: 500));
    expect(find.text(t.home.offline), findsOneWidget);
    await run.step('offline');
    expect(charts().charts.every((c) => c.chart != null), isTrue);
    FakeBilibili.offline = false;
    await until(() => !charts().offline);
    await run.wait(const Duration(seconds: 1));
    expect(offline, findsNothing);
    await run.step('back-online');

    // 只看 YouTube；重開後還是它。
    final chip = find.widgetWithText(
      FilterChipButton,
      'YouTube',
      skipOffstage: false,
    );
    await Scrollable.ensureVisible(tester.element(chip.first), alignment: .5);
    await run.wait(const Duration(milliseconds: 500));
    await tester.tap(chip.first);
    await run.wait(const Duration(seconds: 1));
    await run.step('youtube-only');
    expect(find.byType(ChartCard, skipOffstage: false), findsNWidgets(2));
  });
}
