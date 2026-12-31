import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/library_view.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/common/drag_row.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:fmp/ui/library/library_page.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/playlist_nav.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 自己的歌單從頭做一遍（票 064），全部經過畫面：沒有歌單時建第一張、從搜尋結果加
/// 一首與加好幾首、同一首再加一次、整張播、單擊一首、改順序、移除與復原、改名、找歌
/// 與只看一個音源、刪除、音樂庫的排序與樣子、首頁捷徑。做完接著跑
/// `playlists_restart_run.dart` 看重開之後還在。
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/playlists_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('making, filling, editing and playing playlists', (tester) async {
    final run = await RealRun.launch(tester);
    final desktop = defaultTargetPlatform == TargetPlatform.macOS;
    if (desktop) {
      await run.system('resize', 'resize', ['1280x800']);
      await run.wait(const Duration(seconds: 1));
    }
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    final page = find.byType(PlaylistView);
    final library = find.byType(LibraryPage);
    final side = find.byType(PlaylistNav);
    Finder inside(Finder where, String text) =>
        find.descendant(of: where, matching: find.text(text));
    Future<void> tap(Finder finder) async {
      await tester.tap(
        finder,
        kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
      );
      await run.wait(const Duration(milliseconds: 900));
    }

    Future<void> type(Finder where, String text) async {
      await tester.enterText(
        find.descendant(of: where, matching: find.byType(TextField)),
        text,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await run.wait(const Duration(seconds: 1));
    }

    LocalPlaylist named(String name) =>
        container.read(playlistsProvider)!.firstWhere((p) => p.name == name);
    List<String> songs() => [
      for (final row in tester.widgetList<TrackRow>(
        find.descendant(of: page, matching: find.byType(TrackRow)),
      ))
        row.track.title,
    ];
    Future<void> openFromLibrary(String name) async {
      await openDestination(tester, Destination.library);
      await tap(inside(library, name).first);
      await run.waitFor(page);
    }

    // 沒有歌單：按鈕變成欄位，建好就打開。
    await openDestination(tester, Destination.library);
    await run.step('empty-library');
    await run.slowly(
      'naming-the-first',
      () => tester.tap(find.text(t.shell.library.create)),
      after: const Duration(seconds: 2),
    );
    await type(library, '通勤');
    await run.waitFor(page);
    await run.step('first-playlist-open');

    // 側欄「＋」就地建；手機在音樂庫建。
    if (desktop) {
      await tap(
        find.descendant(
          of: side,
          matching: find.byTooltip(t.shell.library.create),
        ),
      );
      await run.step('naming-in-the-side-bar');
      await type(side, '夜車');
      expect(inside(side, '夜車'), findsOneWidget);
    } else {
      await openDestination(tester, Destination.library);
      await tap(find.bySemanticsLabel(t.shell.library.create).first);
      await type(library, '夜車');
      await run.waitFor(page);
    }

    // 搜尋結果的選單加一首；再加一次只說已經在裡面。
    await openSearch(tester);
    await tester.enterText(find.byType(TextField).first, 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(
      find.byWidgetPredicate((w) => w.key is ValueKey<TrackRef>),
    );
    await run.wait(const Duration(seconds: 1));
    final first = searchResultTrack(tester, 0);
    Future<void> addFirst(String step) async {
      if (desktop) {
        await tester.tap(
          searchResultAt(0),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
      } else {
        await tester.tap(find.byTooltip(t.queue.more).hitTestable().first);
      }
      await run.wait(const Duration(seconds: 1));
      await tap(find.text(t.playlist.addTo.title).last);
      await run.step('$step-picker');
      await tap(find.text('通勤').hitTestable().last);
      await run.step(step);
    }

    await addFirst('added-one');
    expect(find.text(t.playlist.addTo.added(name: '通勤')), findsOneWidget);
    await addFirst('added-again');
    expect(
      find.text(t.playlist.addTo.alreadyThere(name: '通勤')),
      findsOneWidget,
    );
    final once = named('通勤').trackCount;

    // 選好幾首一次加。
    if (desktop) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      for (final i in [0, 1, 2, 3]) {
        await tester.tap(searchResultAt(i), kind: PointerDeviceKind.mouse);
        await run.wait(const Duration(milliseconds: 150));
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await run.wait(const Duration(milliseconds: 500));
      await run.step('several-selected');
    } else {
      await tester.longPress(searchResultAt(0));
      await run.wait(const Duration(milliseconds: 500));
      for (final i in [1, 2, 3]) {
        await tap(searchResultAt(i));
      }
      await run.step('several-selected');
    }
    await tap(find.text(t.playlist.addTo.title).last);
    await run.step('several-picker');
    await tap(find.text('通勤').hitTestable().last);
    await run.step('several-added');
    expect(named('通勤').trackCount, greaterThanOrEqualTo(once + 3));
    if (desktop) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await run.wait(const Duration(seconds: 1));
    }

    // 先放一首，再點進歌單：正在播的不變。
    await playSearchResult(tester, searchResultAt(4));
    await run.waitForStatus(PlaybackStatus.playing);
    final playing = container.read(playbackProvider)!.track.ref;
    if (desktop) {
      await tap(inside(side, '通勤'));
      await run.waitFor(page);
    } else {
      await openFromLibrary('通勤');
    }
    expect(container.read(playbackProvider)!.track.ref, playing);
    await run.step('opened-while-playing');
    expect(songs().first, first.title);

    // 整張播從第一首開始；單擊一首是臨時播放。
    await tap(find.text(t.playlist.playAll).hitTestable());
    await run.waitForStatus(PlaybackStatus.playing);
    expect(container.read(playbackProvider)!.track.ref, first.ref);
    expect(container.read(playingSourceProvider), named('通勤').ref);
    expect(
      container.read(queueProvider).entries,
      hasLength(named('通勤').trackCount),
    );
    await run.step('playing-all');
    await tap(find.descendant(of: page, matching: find.byType(TrackRow)).at(1));
    await run.waitForStatus(PlaybackStatus.playing);
    expect(container.read(temporaryPlayProvider), isNotNull);
    await container.read(playbackProvider.notifier).pause();

    // 拖第一首到第二首後面。
    final before = songs();
    final row = find.descendant(of: page, matching: find.byType(TrackRow));
    if (desktop) {
      await tester.sendEventToBinding(
        PointerHoverEvent(
          position: tester.getCenter(row.first),
          kind: PointerDeviceKind.mouse,
        ),
      );
      await run.wait(const Duration(milliseconds: 400));
    }
    final drag = await tester.startGesture(
      desktop
          ? tester.getCenter(find.byType(DragHandle).first)
          : tester.getCenter(row.first),
      kind: desktop ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
    );
    await run.wait(const Duration(milliseconds: 500));
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, 9));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await run.step('dragging');
    await drag.up();
    await run.wait(const Duration(seconds: 1));
    expect(songs().take(2), [before[1], before[0]]);
    await run.step('dropped');

    // 移除一首、復原，再移除一次。
    Future<void> removeSecond() async {
      if (desktop) {
        await tester.tap(
          row.at(1),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
      } else {
        await tester.tap(
          find.descendant(
            of: row.at(1),
            matching: find.byTooltip(t.queue.more),
          ),
        );
      }
      await run.wait(const Duration(seconds: 1));
    }

    await removeSecond();
    await run.slowly(
      'removing',
      () => tester.tap(find.text(t.playlist.remove).last),
      after: const Duration(milliseconds: 1500),
      slow: 20,
    );
    expect(songs(), isNot(contains(before[0])));
    await tap(find.text(t.playlist.undo));
    expect(songs().take(2), [before[1], before[0]]);
    await removeSecond();
    await tap(find.text(t.playlist.remove).last);

    // 改名。
    await tap(find.bySemanticsLabel(t.playlist.renameLabel(name: '通勤')).first);
    await run.step('renaming');
    await type(page, '通勤路上');
    await run.step('renamed');

    // 找歌。
    if (desktop) {
      await tap(find.byTooltip(t.playlist.find));
      await tester.enterText(
        find.descendant(of: page, matching: find.byType(TextField)),
        songs().last,
      );
      await run.step('finding');
      expect(songs(), hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await run.wait(const Duration(milliseconds: 500));
    }

    // 刪除另一張，要先確認。
    await openFromLibrary('夜車');
    await run.step('empty-playlist');
    await tap(
      find
          .descendant(of: page, matching: find.byTooltip(t.playlist.more))
          .first,
    );
    await tap(find.text(t.playlist.delete));
    await run.step('delete-asks');
    await tap(find.text(t.playlist.deleteConfirm.confirm));
    await run.waitFor(library);
    expect(container.read(playlistsProvider), hasLength(1));

    // 再建兩張，換排序與樣子；桌面在側欄拖一下順序。
    for (final name in ['乙', '甲']) {
      await container.read(playlistsProvider.notifier).create(name);
    }
    await run.wait(const Duration(seconds: 1));
    if (desktop) {
      final from = await tester.startGesture(
        tester.getCenter(inside(side, '甲')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await from.moveBy(const Offset(0, 9));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await run.step('dragging-in-the-side-bar');
      await from.up();
      await run.wait(const Duration(seconds: 1));
      expect(
        [for (final p in container.read(playlistsProvider)!) p.name],
        ['乙', '通勤路上', '甲'],
      );
    }
    await tap(
      find.byTooltip(
        desktop ? t.shell.library.showList : t.shell.library.showWall,
      ),
    );
    await tap(
      find.byTooltip(
        t.shell.library.sort.label(sort: t.shell.library.sort.own),
      ),
    );
    await run.step('sort-menu');
    await tap(find.text(t.shell.library.sort.recent));
    expect(container.read(librarySortProvider), LibrarySort.recent);
    await run.step('library-by-last-played');

    // 播過的歌單在首頁捷徑，名字是現在的。
    await openDestination(tester, Destination.home);
    final tile = find.widgetWithText(ShortcutTile, '通勤路上');
    await run.waitFor(tile);
    await run.step('home-shortcut');
    await tap(inside(tile, '通勤路上'));
    await run.waitFor(page);
    await run.step('opened-from-home');
  });
}
