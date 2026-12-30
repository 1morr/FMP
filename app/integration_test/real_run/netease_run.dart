import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/search/search.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/search/search_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';
import 'fake_netease.dart';
import 'persist_run.dart' show expectFileName;

/// 網易雲（票 078），假的音源：熱歌榜、搜尋與下一頁、和 B 站的歌輪流播、拖進度、
/// 曲目資訊、拿不到整首的三種歌各寫明原因再跳過。最後留下播到一半的佇列，
/// 接著跑 `restore_run.dart` 就是關掉重開：
///
///     dart run tool/device_lock.dart -- bash -c 'dart run tool/real_run.dart -d macos --fake --out <暫存目錄>/netease integration_test/real_run/netease_run.dart && dart run tool/real_run.dart -d macos --fake --out <暫存目錄>/netease-restore integration_test/real_run/restore_run.dart'
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('NetEase songs are found, played next to Bilibili ones, and '
      'say why when they cannot be', (tester) async {
    final run = await RealRun.launch(tester);
    Future<void> resize(String size) async {
      if (!Platform.isMacOS) return;
      await run.system('resize-$size', 'resize', [size]);
      await run.wait(const Duration(milliseconds: 600));
    }

    await resize('1280x800');
    // 榜名跟著 App 的語言，模擬器多半是英文。
    final chart = find.byWidgetPredicate(
      (w) =>
          w is Text && const {'熱歌榜', '热歌榜', 'Hot songs chart'}.contains(w.data),
      skipOffstage: false,
    );
    await run.waitFor(chart);
    await tester.ensureVisible(chart.first);
    await run.step('home-chart');
    expect(chart, findsOneWidget);

    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(find.byTooltip(t.queue.more));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SearchPage)),
    );
    PlaybackState? playback() => container.read(playbackProvider);
    SourceResults results(String id) => container
        .read(searchProvider)!
        .sources
        .firstWhere((s) => s.manifest.id == id);
    Future<void> until(bool Function() condition) => run.waitFor(
      find.byWidgetPredicate((w) => w is MaterialApp && condition()),
      timeout: const Duration(seconds: 40),
    );
    await until(
      () => !results('netease').loading && !results('bilibili').loading,
    );
    await run.step('search-all');

    if (Platform.isMacOS) {
      for (final size in ['720x560', '390x844']) {
        await resize(size);
        await run.step('search-all-$size');
      }
      await resize('1280x800');
    }

    // 篩選與下一頁。
    Future<void> filter(String name) async {
      final chip = find.widgetWithText(FilterChipButton, name);
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await run.wait(const Duration(milliseconds: 500));
    }

    const name = '網易雲音樂';
    await filter(name);
    await run.step('search-netease');
    final list = find
        .ancestor(of: searchResultAt(0), matching: find.byType(Scrollable))
        .first;
    for (var i = 0; i < 20 && results('netease').pages.length < 2; i++) {
      await tester.drag(list, const Offset(0, -400));
      await run.wait(const Duration(milliseconds: 200));
    }
    await until(() => results('netease').pages.length >= 2);
    await run.step('search-next-page');
    final netease = results('netease').tracks;
    final bilibili = results('bilibili').tracks;
    expect(netease[0].duration, const Duration(minutes: 3));
    final queue = container.read(queueProvider.notifier);
    List<QueueEntry> entries() => container.read(queueProvider).entries;

    /// 用那一列的選單加入佇列；篩選到它的音源，列才看得到。
    Future<void> add(Track track) async {
      final row = find.byKey(ValueKey<TrackRef>(track.ref));
      for (var i = 0; i < 30 && row.evaluate().isEmpty; i++) {
        await tester.drag(list, const Offset(0, 300));
        await run.wait(const Duration(milliseconds: 60));
      }
      await Scrollable.ensureVisible(tester.element(row), alignment: 0.3);
      await run.wait(const Duration(milliseconds: 300));
      final before = entries().length;
      await tester.tap(
        find.descendant(of: row, matching: find.byTooltip(t.queue.more)),
      );
      await run.waitFor(find.text(t.queue.actions.addToQueue));
      await run.wait(const Duration(milliseconds: 500));
      await tester.tap(find.text(t.queue.actions.addToQueue));
      await until(
        () =>
            entries().length == before + 1 &&
            find.text(t.queue.actions.addToQueue).evaluate().isEmpty,
      );
    }

    Future<void> sounding(Track track) => until(
      () =>
          playback()?.track.ref == track.ref &&
          playback()?.status == PlaybackStatus.playing &&
          playback()!.position > const Duration(seconds: 1),
    );
    Future<void> next() async {
      await tester.tap(find.byTooltip(t.nowPlaying.next).first);
      await run.wait(const Duration(milliseconds: 200));
    }

    // 輪流：網易雲、B 站、網易雲。
    await add(netease[0]);
    await sounding(netease[0]);
    await filter('Bilibili');
    await add(bilibili[0]);
    await filter(name);
    await add(netease[1]);
    await openQueue(tester);
    final playing = await run.step('playing-netease');
    expect(playing, containsAll([netease[0].title, bilibili[0].title]));
    await closeQueue(tester);

    if (Platform.isMacOS) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await run.waitFor(find.text(t.trackInfo.published));
      expect(await run.step('track-info'), contains('專輯 0'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await run.wait(const Duration(seconds: 1));
    }

    await tester.runAsync(
      () => container
          .read(playbackProvider.notifier)
          .seek(const Duration(minutes: 2)),
    );
    await until(() => playback()!.position > const Duration(seconds: 122));
    await next();
    await sounding(bilibili[0]);
    await run.step('playing-bilibili');
    await next();
    await sounding(netease[1]);

    // 拿不到整首的：各提示一次原因，跳到後面播得了的。
    for (final (index, reason) in [
      (
        FakeNetease.membersOnly,
        t.toast.playback.membership(
          title: netease[FakeNetease.membersOnly].title,
        ),
      ),
      (
        FakeNetease.trialOnly,
        t.toast.playback.trialOnly(
          title: netease[FakeNetease.trialOnly].title,
          source: name,
        ),
      ),
      (
        FakeNetease.loginOnly,
        t.toast.playback.loginRequired(
          title: netease[FakeNetease.loginOnly].title,
          source: name,
        ),
      ),
    ]) {
      final then = netease[index == FakeNetease.loginOnly ? 6 : 2];
      await tester.runAsync(() async {
        await queue.add([netease[index], then]);
      });
      // 佇列原本到底了，等「下一首」變成可以按。
      await run.wait(const Duration(milliseconds: 500));
      await next();
      await run.waitFor(find.textContaining(reason));
      await run.step('skipped-$index');
      await sounding(then);
    }

    // 播到一半就結束；`restore_run.dart` 重開接著看。
    await tester.runAsync(
      () => container
          .read(playbackProvider.notifier)
          .seek(const Duration(minutes: 1)),
    );
    await until(() => playback()!.position >= const Duration(seconds: 67));
    final position = playback()!.position;
    final data = await appDataDirectory();
    await tester.runAsync(() async {
      File('${data.path}/$expectFileName').writeAsStringSync(
        jsonEncode({
          'titles': [for (final e in entries()) e.track.title],
          'current': playback()!.track.title,
          'atLeastMs':
              (position - QueueSaver.positionStep - const Duration(seconds: 1))
                  .inMilliseconds,
          'atMostMs': position.inMilliseconds,
        }),
      );
    });

    final log = File('${data.path}/logs/fmp.log').readAsStringSync();
    expect(log, isNot(contains(FakeNetease.signature)));
    // ignore: avoid_print -- 連過哪些主機、log 寫了什麼是這次實跑的證據。
    print(
      '[netease] log:\n${log.split('\n').where((l) => l.contains('netease')).take(40).join('\n')}',
    );
  });
}
