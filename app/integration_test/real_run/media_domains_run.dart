import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/search/search_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';
import 'fake_bilibili.dart';

/// 插件的媒體網域（票 077），假的 B 站：排行榜、搜尋、播放、下一首、分 P、曲目
/// 資訊照舊；播放網址在沒宣告的主機的那幾首跳過，一次都不連過去。
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/media_domains_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bilibili works as before; undeclared media hosts are skipped', (
    tester,
  ) async {
    final run = await RealRun.launch(tester);
    final source = HttpOverrides.current! as FakeBilibili;

    // 排行榜。
    await run.waitFor(find.byType(TrackRow));
    if (Platform.isMacOS) {
      await run.system('resize', 'resize', ['1280x900']);
    }
    await run.step('chart');

    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final more = find.byTooltip(t.queue.more);
    await run.waitFor(more);
    await run.step('search');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SearchPage)),
    );
    PlaybackState? playback() => container.read(playbackProvider);
    final track = {
      for (var i = 0; i < 6; i++) i: searchResultTrack(tester, i).ref,
    };
    Future<void> sounding(TrackRef ref) async {
      await run.waitFor(
        find.byWidgetPredicate(
          (w) =>
              w is MaterialApp &&
              playback()?.track.ref == ref &&
              playback()?.status == PlaybackStatus.playing &&
              playback()!.position > const Duration(seconds: 1),
        ),
        timeout: const Duration(seconds: 40),
      );
    }

    Future<void> next() async =>
        tester.tap(find.byTooltip(t.nowPlaying.next).first);

    /// 第 [index] 首那一列上的按鈕，捲到上半部（底下有播放膠囊蓋著）。以曲目
    /// 認列：捲過之後「第幾列」就不一樣了。
    Future<Finder> inRow(int index, String tooltip) async {
      final button = find.descendant(
        of: find.byKey(ValueKey<TrackRef>(track[index]!)),
        matching: find.byTooltip(tooltip),
      );
      await Scrollable.ensureVisible(tester.element(button), alignment: 0.3);
      await run.wait(const Duration(milliseconds: 300));
      return button;
    }

    for (final index in [
      0,
      1,
      FakeBilibili.redirectedAway,
      FakeBilibili.undeclared,
      FakeBilibili.undeclaredMain,
    ]) {
      await tester.tap(await inRow(index, t.queue.more));
      await run.waitFor(find.text(t.queue.actions.addToQueue));
      await run.wait(const Duration(milliseconds: 600));
      await tester.tap(find.text(t.queue.actions.addToQueue));
      await run.wait(const Duration(milliseconds: 600));
    }

    await run.step('queued');

    // 播放與下一首。
    await sounding(track[0]!);
    await run.step('playing');
    await next();
    await sounding(track[1]!);
    await run.step('next');

    // 曲目資訊。
    if (Platform.isMacOS) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await run.waitFor(find.text(t.trackInfo.published));
      await run.step('track-info');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await run.wait(const Duration(seconds: 1));
    }

    // 轉去沒宣告的主機、整首都沒宣告：各跳過一次，接到有備用網址的那首。
    final failed = <TrackRef>{};
    container.listen(playbackProvider, (_, state) {
      if (state?.status == PlaybackStatus.failed) failed.add(state!.track.ref);
    });
    await next();
    await run.waitFor(
      find.byWidgetPredicate((w) => w is MaterialApp && failed.isNotEmpty),
    );
    await run.step('skipping');
    await sounding(track[FakeBilibili.undeclaredMain]!);
    await run.step('skipped');
    expect(failed, {
      track[FakeBilibili.redirectedAway],
      track[FakeBilibili.undeclared],
    });

    // 分 P：第 3 個結果有 4 個。
    await tester.tap(await inRow(2, t.search.parts.expand));
    await run.waitFor(find.text(t.search.parts.number(n: 2)));
    expect(await run.step('parts'), contains('第 2 段'));

    final hosts = source.hosts.toList()..sort();
    // ignore: avoid_print -- 連過哪些主機是這次實跑的證據。
    print('[media] connected to: ${hosts.join(', ')}');
    expect(hosts, contains('upos-sz-mirror.bilivideo.com'));
    expect(
      hosts.where((h) => h.endsWith(FakeBilibili.undeclaredHost)),
      isEmpty,
    );

    final log = File('${(await appDataDirectory()).path}/logs/fmp.log');
    final text = log.readAsStringSync();
    expect(text, contains(FakeBilibili.undeclaredHost));
    expect(text, isNot(contains('upsig=FAKE')));
    // ignore: avoid_print -- 同上。
    print(
      '[media] log:\n${text.split('\n').where((l) => l.contains(RegExp('media|playurl|Playback failed|Blocked'))).join('\n')}',
    );
  });
}
