import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/router.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'driver.dart';
import 'fake_bilibili.dart';

/// 首頁遇到一個音源連不上（票 086）：寫是哪個、只重抓它，App 在背景或首頁被蓋住時不看
/// 網路；電腦另外走捷徑的鍵盤與換行的榜名。只能用假的音源：
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/charts_network_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('one source is down', (tester) async {
    final run = await RealRun.launch(tester);
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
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

    void note(String what) => print('[network] $what'); // ignore: avoid_print
    int toYoutube() =>
        FakeBilibili.tries.where((h) => h.contains('youtube')).length;
    Future<int> triesIn(String what, Future<void> Function() during) async {
      final before = toYoutube();
      await during();
      final tries = toYoutube() - before;
      note('$what: $tries connections to YouTube');
      return tries;
    }

    Future<void> twelve() => run.wait(const Duration(seconds: 12));
    GoRouter router() =>
        GoRouter.of(tester.element(find.byType(HomePage, skipOffstage: false)));

    await until(
      () => !charts().starting && charts().charts.every((c) => !c.loading),
    );
    if (mac) await run.system('resize', 'resize', ['1280x800']);
    await run.wait(const Duration(seconds: 1));

    // 有一首歌，播放頁才打得開。
    await tester.tap(
      find.descendant(
        of: find.byType(ShortcutTile).first,
        matching: find.text(t.home.today),
      ),
    );
    await run.waitFor(find.text(t.playlist.playAll));
    await tester.tap(find.text(t.playlist.playAll));
    await run.waitForStatus(PlaybackStatus.playing);
    await container.read(playbackProvider.notifier).pause();
    await tester.tap(find.byTooltip(t.playlist.back));
    await run.wait(const Duration(seconds: 1));

    // YouTube 斷了：寫是它，榜都還在；重試只問它。
    FakeBilibili.down = {'youtube'};
    await container.read(chartsProvider.notifier).refresh();
    final text = find.text(t.home.unreachable(sources: 'YouTube'));
    await run.waitFor(text);
    expect(find.text(t.home.offline), findsNothing);
    expect(charts().charts.every((c) => c.chart != null), isTrue);
    await Scrollable.ensureVisible(tester.element(text), alignment: .6);
    await run.step('youtube-down');
    FakeBilibili.tries.clear();
    await tester.tap(find.text(t.search.error.retry).first);
    await run.wait(const Duration(seconds: 2));
    note('retry asked ${FakeBilibili.tries.toSet()}');
    expect(FakeBilibili.tries, isNotEmpty);
    expect(FakeBilibili.tries.every((h) => h.contains('youtube')), isTrue);
    expect(text, findsOneWidget);

    expect(await triesIn('home, 12 s', twelve), greaterThan(0));

    // 首頁被別頁、播放頁蓋住：不看；回來就看。
    for (final (name, path, page) in [
      ('recommended', recommendedPath, null),
      ('player', playerPath, PlayerPage),
    ]) {
      router().push(path);
      await run.wait(const Duration(seconds: 2));
      if (page != null) expect(find.byType(page), findsOneWidget);
      expect(await triesIn('under $name, 12 s', twelve), 0);
      await run.step('under-$name');
      expect(
        await triesIn('back from $name, 3 s', () async {
          router().pop();
          await run.wait(const Duration(seconds: 3));
        }),
        greaterThan(0),
      );
    }

    // 進背景：不看；回來就看。背景裡不出幀，不能 pump。
    if (mac) {
      await run.system('background', 'background');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 2)),
      );
      expect(
        await triesIn(
          'in the background (${tester.binding.lifecycleState?.name}), 15 s',
          () => tester.runAsync(
            () => Future<void>.delayed(const Duration(seconds: 15)),
          ),
        ),
        0,
      );
      expect(
        await triesIn('back in front, 4 s', () async {
          await run.system('foreground', 'foreground');
          await run.wait(const Duration(seconds: 4));
        }),
        greaterThan(0),
      );
      expect(text, findsOneWidget);
    }

    // 恢復：自己消失。
    FakeBilibili.down = {};
    await until(() => charts().unreachable.isEmpty, seconds: 45);
    await run.wait(const Duration(seconds: 1));
    expect(text, findsNothing);
    await run.step('youtube-back');

    // 全部斷：沒有網路。
    FakeBilibili.down = {'bilibili', 'youtube', '163'};
    await container.read(chartsProvider.notifier).refresh();
    await run.waitFor(find.text(t.home.offline));
    await run.step('all-down');
    FakeBilibili.down = {};
    await until(() => charts().unreachable.isEmpty);

    if (mac) {
      // 捷徑：一個 Tab 停點，方向鍵換格，Tab 到播放鈕。
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await run.wait(const Duration(milliseconds: 300));
      }

      final position = tester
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
      position.jumpTo(0);
      await run.wait(const Duration(milliseconds: 300));
      String? on() => FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<ShortcutTile>()
          ?.title;
      for (var i = 0; i < 20 && on() == null; i++) {
        await press(LogicalKeyboardKey.tab);
      }
      final titles = [
        for (final tile in tester.widgetList<ShortcutTile>(
          find.byType(ShortcutTile),
        ))
          tile.title,
      ];
      note('shortcuts: $titles');
      expect(on(), titles[0]);
      await press(LogicalKeyboardKey.arrowRight);
      expect(on(), titles[1]);
      await press(LogicalKeyboardKey.arrowDown);
      expect(on(), titles[4]);
      await run.step('keyboard-tile');
      await press(LogicalKeyboardKey.tab);
      expect(on(), titles[4]);
      await run.step('keyboard-play');
      await press(LogicalKeyboardKey.tab);
      expect(on(), isNull);

      // 寬的首頁；窄的整張榜，榜名換行。
      await run.system('resize', 'resize', ['1680x900']);
      await run.wait(const Duration(seconds: 1));
      await run.step('wide');
      await run.system('resize', 'resize', ['760x800']);
      await run.wait(const Duration(seconds: 1));
    }
    const ChartRef hot = (pluginId: 'netease', chartId: 'hot');
    openChart(tester.element(find.byType(HomePage)), hot);
    await run.waitFor(find.byType(PlaylistView));
    await run.wait(const Duration(seconds: 1));
    await run.step('whole-chart');
  });
}
