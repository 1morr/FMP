import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/library_view.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:fmp/ui/home/mix_card.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:fmp/ui/library/library_page.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 自己的歌單的樣子（票 064）：音樂庫（封面牆、清單）、側欄、歌單頁、加入歌單與加歌，
/// 與首頁上隨心聽旁邊的歌單捷徑。macOS 截 1280×800、720×560、2560×1440，再把視窗縮到
/// 手機寬截主要的幾頁；手機截自己的大小；深淺色各一次。名稱長短不一，要假的音源給封面：
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/playlists_look_run.dart
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('playlists at every size, dark and light', (tester) async {
    final run = await RealRun.launch(tester);
    final desktop = defaultTargetPlatform == TargetPlatform.macOS;
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    final playlists = container.read(playlistsProvider.notifier);
    final refs = <LocalPlaylistRef>[];
    await tester.runAsync(() async {
      for (final (i, name) in _names.indexed.toList().reversed) {
        final ref = await playlists.create(name);
        await playlists.add(ref, [
          for (var k = 0; k < (i == 2 ? 0 : 5 + i * 7 % 40); k++)
            _song(i * 13 + k),
        ]);
        refs.insert(0, ref);
      }
      // 前三張有歌的常聽，首頁才有它們的捷徑。
      for (final i in [0, 1, 3]) {
        container
            .read(listPlaysProvider.notifier)
            .record(refs[i], title: _names[i]);
      }
    });
    await run.wait(const Duration(seconds: 1));
    BuildContext page() => tester.element(find.byType(Navigator).last);
    Future<void> escape() async {
      Navigator.of(page(), rootNavigator: true).pop();
      await run.wait(const Duration(milliseconds: 700));
    }

    Future<void> hover(Finder finder) => tester.sendEventToBinding(
      PointerHoverEvent(
        position: tester.getCenter(finder),
        kind: PointerDeviceKind.mouse,
      ),
    );

    Future<void> home(String at) async {
      await openDestination(tester, Destination.home);
      await run.waitFor(find.widgetWithText(ShortcutTile, _names.first));
      expect(find.byType(MixCardView), findsOneWidget);
      await run.step('$at-home');
    }

    Future<void> pages(String at, {required bool phone}) async {
      final layout = libraryLayoutProvider(phone).notifier;
      await openDestination(tester, Destination.library);
      await run.waitFor(find.byType(LibraryPage));
      await container.read(layout).set(LibraryLayout.wall);
      await run.wait(const Duration(milliseconds: 500));
      if (!phone) {
        // 用手指點過之後框架不顯示滑鼠移過的樣子。
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        await hover(find.byType(CoverCard).first);
      }
      await run.step('$at-wall');
      await container.read(layout).set(LibraryLayout.list);
      await run.step('$at-list');

      openLocalPlaylist(page(), refs[1]);
      await run.waitFor(find.byType(PlaylistView));
      await run.wait(const Duration(seconds: 1));
      final song = find.text(_song(13 + 1).title).hitTestable();
      if (!phone) await hover(song.first);
      await run.step('$at-playlist');
      if (phone) {
        final more = find.descendant(
          of: find.byType(PlaylistView),
          matching: find.byTooltip(t.queue.more),
        );
        await tester.tap(more.hitTestable().at(1));
        await run.wait(const Duration(seconds: 1));
        await tester.tap(find.text(t.playlist.addTo.title));
        await run.step('$at-add-to');
        await escape();
      } else {
        await tester.tap(song.first, buttons: kSecondaryButton);
        await run.wait(const Duration(milliseconds: 600));
        await tester.tap(find.text(t.playlist.addTo.title));
        await run.step('$at-add-to');
        await escape();
      }
      final add = find.byTooltip(t.playlist.add).hitTestable();
      await tester.tap(
        add.evaluate().isNotEmpty ? add.first : find.text(t.playlist.add),
      );
      await run.step('$at-add-songs');
      await escape();

      if (phone) {
        await tester.tap(find.byTooltip(t.playlist.more).hitTestable().first);
        await run.wait(const Duration(seconds: 1));
        await tester.tap(find.text(t.playlist.arrange));
        await run.wait(const Duration(milliseconds: 500));
        for (final i in [14, 15]) {
          await tester.tap(find.text(_song(i).title).hitTestable().first);
          await run.wait(const Duration(milliseconds: 200));
        }
        await run.step('$at-arrange');
        await tester.tap(find.bySemanticsLabel(t.playlist.done).first);
        await run.wait(const Duration(seconds: 1));
      }

      openLocalPlaylist(page(), refs[2]);
      await run.wait(const Duration(seconds: 1));
      await run.step('$at-empty-playlist');
      await tester.tap(find.byTooltip(t.playlist.back));
      await run.wait(const Duration(seconds: 1));
      await home(at);
    }

    /// 桌面的視窗縮到手機寬。
    Future<void> narrow(String at) async {
      await openDestination(tester, Destination.library);
      await run.waitFor(find.byType(LibraryPage));
      final layout = container.read(libraryLayoutProvider(true).notifier);
      await layout.set(LibraryLayout.wall);
      await run.step('$at-wall');
      await layout.set(LibraryLayout.list);
      await run.step('$at-list');
      openLocalPlaylist(page(), refs[1]);
      await run.waitFor(find.byType(PlaylistView));
      await run.wait(const Duration(seconds: 1));
      await run.step('$at-playlist');
      await tester.tap(find.byTooltip(t.playlist.back));
      await run.wait(const Duration(seconds: 1));
      await home(at);
    }

    Future<void> both(
      String size,
      Future<void> Function(String at) pages,
    ) async {
      for (final value in [Brightness.dark, Brightness.light]) {
        binding.platformDispatcher.platformBrightnessTestValue = value;
        await run.wait(const Duration(milliseconds: 500));
        await pages('$size-${value.name}');
      }
    }

    if (!desktop) return both('phone', (at) => pages(at, phone: true));
    for (final size in ['1280x800', '720x560', '2560x1440']) {
      await run.system('resize-$size', 'resize', [size]);
      await run.wait(const Duration(seconds: 1));
      await both(size, (at) => pages(at, phone: false));
    }
    await run.system('resize-390x844', 'resize', ['390x844']);
    await run.wait(const Duration(seconds: 1));
    await both('390x844', narrow);
  });
}

const _names = [
  '通勤',
  '一個人加班到很晚的時候，從第一首放到最後一首都不用切歌',
  '新的，還沒整理',
  'Late Night Drive — slow jams, city pop & everything in between',
  '下雨天',
  '粤语老歌，爸妈也会跟着唱',
  'KTV 必點（男生 Key 低一點、不要飆高音的版本）',
  '作業用BGM・夜に聴きたいゲーム音楽まとめ【保存版】',
  '睡前',
  'supercalifragilistic_mix_final_v2_REALLY_final',
  '洗澡唱',
  '健身房',
  '前奏一出來就知道是哪一首',
  '沒有人聲，開會前專心看文件用的',
  '長途車上大家都不會抗議的歌單',
  '想學會彈的歌',
];

const _titles = [
  '海邊的信',
  '左轉燈 (1000 Times +1)',
  '【翻唱】風起的時候我會想起那年夏天在屋頂上看的星星（完整版）',
  'Midnight City Lights',
  '紅',
  '夜に駆けるまで、あと少しだけ隣にいて【歌ってみた】',
];

Track _song(int i) => Track(
  ref: TrackRef(
    pluginId: const ['bilibili', 'youtube', 'netease'][i % 3],
    trackId: 'look$i',
  ),
  title: '${_titles[i % _titles.length]} $i',
  author: const ['林夏', '一個名字很長很長的翻唱社團官方頻道', 'Demo'][i % 3],
  duration: Duration(seconds: 150 + i * 7 % 200),
  coverUrl: 'https://i0.hdslb.com/bfs/archive/look$i.jpg',
);
