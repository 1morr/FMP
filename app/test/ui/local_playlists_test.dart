import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/search/parts.dart';
import 'package:fmp/search/search.dart';
import 'package:fmp/ui/playlist/add_songs.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/library_view.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/name_field.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:fmp/ui/common/selection_action_bar.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/common/drag_row.dart';
import 'package:fmp/ui/common/glass_menu.dart' show headsFor;
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:fmp/ui/library/library_page.dart';
import 'package:fmp/ui/playlist/playlist_picker.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/ui/shell/nav_rail.dart';
import 'package:fmp/ui/shell/playlist_nav.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

import '../support/motion.dart' as motion;

const phone = Size(390, 844);
const medium = Size(720, 560);
const desktop = Size(1440, 900);
const huge = Size(2560, 1440);

/// 自己的歌單的三個畫面（票 064、決定 0172）：音樂庫、側欄、歌單頁。資料庫是記憶體裡
/// 真的那一個，播放換成假的。
void main() {
  late Directory logDir;
  late Log log;
  late PluginHost host;
  late List<String> temporary;

  /// 「加歌」問了音源什麼。
  late List<String> asked;
  late ProviderContainer container;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    logDir = Directory.systemTemp.createTempSync('fmp_local_playlists_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    host = PluginHost(
      bundles: [
        for (final id in ['one', 'two'])
          PluginBundle(
            manifest: jsonEncode({
              'id': id,
              'name': id.toUpperCase(),
              'version': '1.0.0',
              'capabilities': ['search', 'listParts'],
              'domains': ['api.example.com'],
            }),
            code: '',
          ),
      ],
      log: log,
    );
    temporary = [];
    asked = [];
  });
  tearDown(() async {
    LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale);
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  /// 開 App；[lists] 是名稱與裡面的歌，照畫面由上到下。
  Future<List<LocalPlaylistRef>> start(
    WidgetTester tester,
    Size size, {
    Map<String, List<Track>> lists = const {},
    List<Track> heard = const [],
    bool reduceMotion = false,
    AppError? searchFails,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (reduceMotion) motion.reduceMotion(tester);
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          pluginHostProvider.overrideWith((_) => host),
          chartsProvider.overrideWith(_NoCharts.new),
          recommendationsProvider.overrideWith(_NoRecommendations.new),
          savedPlayHistoryProvider.overrideWithValue(heard),
          playbackProvider.overrideWith(_SilentPlayback.new),
          queueProvider.overrideWith(() => _FakeQueue(temporary)),
          addSongsSearchProvider.overrideWith(
            () => _FakeSearch(host.plugins.first.manifest, searchFails, asked),
          ),
          partsProvider.overrideWith(
            (ref, track) async => [
              for (var i = 1; i < 4; i++)
                Track(
                  ref: TrackRef(
                    pluginId: track.ref.pluginId,
                    trackId: '${track.ref.trackId}#$i',
                  ),
                  title: '${track.title} P$i',
                  author: track.author,
                ),
            ],
          ),
        ],
      ),
    );
    container = ProviderScope.containerOf(tester.element(find.byType(FmpApp)));
    final refs = <LocalPlaylistRef>[];
    for (final MapEntry(:key, :value) in lists.entries.toList().reversed) {
      final ref = await container.read(playlistsProvider.notifier).create(key);
      await container.read(playlistsProvider.notifier).add(ref, value);
      refs.insert(0, ref);
    }
    await settle(tester);
    return refs;
  }

  List<String> songsShown(WidgetTester tester) => [
    for (final row in tester.widgetList<TrackRow>(
      find.descendant(
        of: find.byType(PlaylistView),
        matching: find.byType(TrackRow),
      ),
    ))
      row.track.title,
  ];
  final page = find.byType(PlaylistView);
  final side = find.byType(PlaylistNav);
  final library = find.byType(LibraryPage);
  Finder inside(Finder where, String text) =>
      find.descendant(of: where, matching: find.text(text));
  Finder button(String label) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == label,
  );
  Future<void> tap(WidgetTester tester, Finder finder) async {
    // 用手指點過之後框架不顯示滑鼠移過的樣子。
    await tester.tap(
      finder,
      kind: tester.view.physicalSize == phone
          ? PointerDeviceKind.touch
          : PointerDeviceKind.mouse,
    );
    await settle(tester);
  }

  Future<void> openLibrary(WidgetTester tester) async {
    final tab = inside(find.byType(Scaffold), t.shell.nav.library);
    await tap(
      tester,
      tab.evaluate().isNotEmpty
          ? tab.first
          : find.byTooltip(t.shell.nav.library),
    );
    expect(library, findsOneWidget);
  }

  Future<void> hover(WidgetTester tester, Finder finder) async {
    await tester.sendEventToBinding(
      PointerHoverEvent(
        position: tester.getCenter(finder),
        kind: PointerDeviceKind.mouse,
      ),
    );
    await settle(tester);
  }

  Future<void> rightClick(WidgetTester tester, Finder finder) async {
    await tester.tap(
      finder,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
  }

  const mac = TargetPlatformVariant({TargetPlatform.macOS});
  final three = {
    'Mix': [song(1), song(2, source: 'two'), song(3)],
    'Late Night Drive, slow jams, city pop and everything in between': [
      song(4),
    ],
    'Empty': <Track>[],
  };

  for (final (name, size) in [
    ('phone', phone),
    ('medium', medium),
    ('desktop', desktop),
    ('huge', huge),
  ]) {
    testWidgets(
      'the library and a playlist fit on $name',
      (tester) async {
        await start(tester, size, lists: three);
        await openLibrary(tester);
        expect(inside(library, 'Mix'), findsOneWidget);
        await tap(tester, inside(library, 'Mix'));
        expect(page, findsOneWidget);
        expect(songsShown(tester), ['Song 1', 'Song 2', 'Song 3']);
        await tap(tester, find.byTooltip(t.playlist.back));
        expect(library, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: size == phone
          ? const TargetPlatformVariant({TargetPlatform.iOS})
          : mac,
    );
  }

  testWidgets('the side bar opens a playlist without playing it', (
    tester,
  ) async {
    await start(tester, desktop, lists: three);
    await tap(tester, inside(side, 'Mix'));
    expect(page, findsOneWidget);
    expect(songsShown(tester), hasLength(3));
    expect(temporary, isEmpty);
    // 再點另一張是換掉，不是疊上去：返回一次就回首頁。
    await tap(tester, inside(side, 'Empty'));
    expect(page, findsOneWidget);
    await tap(tester, find.byTooltip(t.playlist.back));
    expect(page, findsNothing);
  }, variant: mac);

  testWidgets('a playlist is made in place in the side bar', (tester) async {
    await start(tester, desktop, lists: three);
    await tap(
      tester,
      find.descendant(
        of: side,
        matching: find.byTooltip(t.shell.library.create),
      ),
    );
    await tester.enterText(
      find.descendant(of: side, matching: find.byType(TextField)),
      '  夜  車 ',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(inside(side, '夜 車'), findsOneWidget);
    expect(container.read(playlistsProvider)!.first.name, '夜 車');
    expect(page, findsNothing);
  }, variant: mac);

  testWidgets('dragging in the side bar reorders the library too', (
    tester,
  ) async {
    await start(tester, desktop, lists: three);
    await openLibrary(tester);
    final from = tester.getCenter(inside(side, 'Mix'));
    final mouse = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await mouse.moveBy(const Offset(0, 9));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await mouse.up();
    await settle(tester);
    expect(container.read(playlistsProvider)!.last.name, 'Mix');
    final cards = [
      for (final card in tester.widgetList<CoverCard>(find.byType(CoverCard)))
        card.title,
    ];
    expect(cards.last, 'Mix');
  }, variant: mac);

  testWidgets('removing folds the row away, and undo brings it back', (
    tester,
  ) async {
    await start(tester, desktop, lists: three);
    await tap(tester, inside(side, 'Mix'));
    await rightClick(tester, find.text('Song 2'));
    await tester.tap(find.text(t.playlist.remove));
    await tester.pump();
    double bottom() => tester.getTopLeft(find.text('Song 3')).dy;
    final before = bottom();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(inside(page, 'Song 2'), findsOneWidget, reason: 'still folding');
    expect(before - bottom(), inExclusiveRange(1, TrackRow.height66 - 1));
    await settle(tester);
    expect(songsShown(tester), ['Song 1', 'Song 3']);
    await tap(tester, find.text(t.playlist.undo));
    expect(songsShown(tester), ['Song 1', 'Song 2', 'Song 3']);
  }, variant: mac);

  testWidgets(
    'finding and one source work together; play all is the rest too',
    (tester) async {
      await start(
        tester,
        desktop,
        lists: {
          'Mix': [
            for (var i = 1; i < 9; i++)
              song(i, source: i.isEven ? 'two' : 'one'),
            song(12, source: 'two'),
          ],
        },
      );
      await tap(tester, inside(side, 'Mix'));
      await tap(tester, find.widgetWithText(GestureDetector, 'TWO').last);
      expect(songsShown(tester), [
        'Song 2',
        'Song 4',
        'Song 6',
        'Song 8',
        'Song 12',
      ]);
      await tap(tester, find.byTooltip(t.playlist.find));
      await tester.enterText(
        find.descendant(of: page, matching: find.byType(TextField)),
        'song 2',
      );
      await settle(tester);
      expect(songsShown(tester), ['Song 2']);
      // 播的是整張，不是看得到的那一首。
      List<String> queued() => [
        for (final entry in container.read(queueProvider).entries)
          entry.track.title,
      ];
      await tap(tester, find.text(t.playlist.playAll));
      expect(queued(), [
        for (final i in [1, 2, 3, 4, 5, 6, 7, 8, 12]) 'Song $i',
      ]);
      await tap(tester, find.text(t.playlist.shuffle));
      expect(queued(), hasLength(9));
      expect(container.read(queueProvider).shuffled, isTrue);
    },
    variant: mac,
  );

  testWidgets('a song goes into a playlist from its menu', (tester) async {
    final [mix, _, empty] = await start(tester, desktop, lists: three);
    await tap(tester, inside(side, 'Mix'));
    await rightClick(tester, find.text('Song 3'));
    await tap(tester, find.text(t.playlist.addTo.title));
    await tap(tester, find.text('Empty').last);
    expect(find.text(t.playlist.addTo.added(name: 'Empty')), findsOneWidget);
    final playlists = container.read(playlistsProvider.notifier);
    expect(playlists.find(empty)!.trackCount, 1);
    // 同一首再加一次：只說已經在裡面。
    await rightClick(tester, find.text('Song 3'));
    await tap(tester, find.text(t.playlist.addTo.title));
    await tap(tester, find.text('Empty').last);
    expect(
      find.text(t.playlist.addTo.alreadyThere(name: 'Empty')),
      findsOneWidget,
    );
    expect(playlists.find(empty)!.trackCount, 1);
    expect(playlists.find(mix)!.trackCount, 3);
  }, variant: mac);

  testWidgets('no playlist yet: the button turns into the name field', (
    tester,
  ) async {
    await start(tester, desktop, heard: [song(7), song(8), song(9)]);
    expect(inside(side, t.shell.library.playlists), findsNothing);
    await openLibrary(tester);
    await tap(tester, find.text(t.shell.library.create));
    await tester.enterText(
      find.descendant(of: library, matching: find.byType(TextField)),
      '第一張',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(page, findsOneWidget);
    expect(inside(side, '第一張'), findsOneWidget);
    // 空的歌單直接列最近聽的，按「＋」就加進去。
    await tap(tester, button(t.playlist.addSongs.add(title: 'Song 8')).first);
    expect(songsShown(tester), ['Song 8']);
  }, variant: mac);

  testWidgets('renaming on the page, and undo', (tester) async {
    await start(tester, desktop, lists: three);
    await tap(tester, inside(side, 'Mix'));
    await tap(tester, button(t.playlist.renameLabel(name: 'Mix')).first);
    await tester.enterText(
      find.descendant(of: page, matching: find.byType(TextField)),
      'Mixed',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(inside(side, 'Mixed'), findsOneWidget);
    await tap(tester, find.text(t.playlist.undo));
    expect(inside(side, 'Mix'), findsOneWidget);
  }, variant: mac);

  testWidgets('deleting asks first, then goes to the library', (tester) async {
    await start(tester, desktop, lists: three);
    await tap(tester, inside(side, 'Mix'));
    await tap(tester, find.byTooltip(t.playlist.more).first);
    await tap(tester, find.text(t.playlist.delete));
    await tap(tester, find.text(t.playlist.deleteConfirm.cancel));
    expect(page, findsOneWidget);
    await tap(tester, find.byTooltip(t.playlist.more).first);
    await tap(tester, find.text(t.playlist.delete));
    await tap(tester, find.text(t.playlist.deleteConfirm.confirm));
    expect(page, findsNothing);
    expect(library, findsOneWidget);
    expect(inside(side, 'Mix'), findsNothing);
  }, variant: mac);

  testWidgets('cards have no play button until the mouse is on them', (
    tester,
  ) async {
    await start(tester, desktop, lists: three);
    await openLibrary(tester);
    final card = find.widgetWithText(CoverCard, 'Mix');
    final play = find.descendant(
      of: card,
      matching: find.byTooltip(t.nowPlaying.play),
    );
    double shown() => tester
        .widget<FadeTransition>(
          find.ancestor(of: play, matching: find.byType(FadeTransition)).first,
        )
        .opacity
        .value;
    expect(shown(), 0);
    await hover(tester, card);
    expect(shown(), 1);
    await tap(tester, play);
    expect(page, findsNothing);
    expect(container.read(playingSourceProvider), isA<LocalPlaylistRef>());
  }, variant: mac);

  testWidgets('sort and layout are kept', (tester) async {
    await start(tester, desktop, lists: three);
    await openLibrary(tester);
    await tap(tester, find.byTooltip(t.shell.library.showList));
    expect(find.byType(CoverCard), findsNothing);
    await tap(
      tester,
      find.byTooltip(
        t.shell.library.sort.label(sort: t.shell.library.sort.own),
      ),
    );
    await tap(tester, find.text(t.shell.library.sort.name));
    expect(container.read(librarySortProvider), LibrarySort.name);
    expect(container.read(libraryLayoutProvider(false)), LibraryLayout.list);
    final names = [
      for (final p in container.read(sortedPlaylistsProvider)!) p.name,
    ];
    expect(names, [...names]..sort());
  }, variant: mac);

  testWidgets('the rail makes one in the library', (tester) async {
    await start(tester, medium, lists: three);
    await tap(
      tester,
      find.descendant(
        of: find.byType(NavRail),
        matching: find.byTooltip(t.shell.library.create),
      ),
    );
    await tester.enterText(
      find.descendant(of: library, matching: find.byType(TextField)),
      'From the rail',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(page, findsOneWidget);
    expect(container.read(playlistsProvider)!.first.name, 'From the rail');
  }, variant: mac);

  testWidgets('keys move and remove a song', (tester) async {
    await start(tester, desktop, lists: three);
    await tap(tester, inside(side, 'Mix'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.text('Song 1'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settle(tester);
    expect(songsShown(tester), ['Song 2', 'Song 1', 'Song 3']);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await settle(tester);
    expect(songsShown(tester), ['Song 2', 'Song 3']);
  }, variant: mac);

  testWidgets('phone: picking several, reordering and removing', (
    tester,
  ) async {
    await start(tester, phone, lists: three);
    await openLibrary(tester);
    await tap(tester, inside(library, 'Mix'));
    await tap(tester, find.byTooltip(t.playlist.more).first);
    await tap(tester, find.text(t.playlist.arrange));
    await tap(tester, find.text('Song 1'));
    await tap(tester, find.text('Song 3'));
    expect(temporary, isEmpty);
    await tap(tester, find.text(t.playlist.removeShort));
    expect(songsShown(tester), ['Song 2']);
    await tap(tester, button(t.playlist.done).first);
    expect(find.text(t.playlist.removeShort), findsNothing);
    expect(page, findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  test('the mouse may cut across other items on its way to the panel', () {
    const panel = Rect.fromLTWH(300, 100, 272, 400);
    bool heads(Offset from, Offset to) => headsFor(panel, from: from, to: to);
    expect(heads(const Offset(200, 120), const Offset(215, 160)), isTrue);
    expect(heads(const Offset(200, 120), const Offset(200, 160)), isFalse);
    expect(heads(const Offset(200, 120), const Offset(190, 121)), isFalse);
    expect(heads(const Offset(200, 120), const Offset(204, 60)), isFalse);
    // 開在左邊時反過來。
    const left = Rect.fromLTWH(20, 100, 272, 400);
    expect(
      headsFor(left, from: const Offset(400, 120), to: const Offset(385, 150)),
      isTrue,
    );
  });

  testWidgets('the panel opens after a pause, survives a diagonal move and '
      'closes when the mouse stays elsewhere', (tester) async {
    await start(tester, desktop, lists: three);
    await tap(tester, inside(side, 'Mix'));
    await rightClick(tester, find.text('Song 1'));
    Future<void> move(Offset to) => tester.sendEventToBinding(
      PointerHoverEvent(position: to, kind: PointerDeviceKind.mouse),
    );
    final item = tester.getCenter(find.text(t.playlist.addTo.title));
    final picker = find.byType(PlaylistPicker);
    await move(item);
    await tester.pump(const Duration(milliseconds: 100));
    expect(picker, findsNothing);
    await tester.pump(const Duration(milliseconds: 40));
    expect(picker, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));

    // 斜著往下移，經過下面的項目；每一步都往那一塊靠近。
    var at = item;
    for (var i = 0; i < 5; i++) {
      at += const Offset(12, 8);
      await move(at);
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(picker, findsOneWidget);
    // 停在別的項目上不動就收。
    await move(tester.getCenter(find.text(t.queue.actions.playNext)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(picker, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(picker, findsNothing);
  }, variant: mac);

  testWidgets('keys open the panel, make a playlist there and Open shows it', (
    tester,
  ) async {
    await start(tester, desktop, lists: three);
    await tap(tester, inside(side, 'Mix'));
    await rightClick(tester, find.text('Song 1'));
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester);
    final picker = find.byType(PlaylistPicker);
    expect(picker, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tester.enterText(
      find.descendant(of: picker, matching: find.byType(TextField)),
      'Fresh',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(picker, findsNothing);
    await tap(tester, find.text(t.playlist.addTo.open));
    expect(songsShown(tester), ['Song 1']);
    expect(tester.widget<PlaylistView>(page).title, 'Fresh');
  }, variant: mac);

  testWidgets('several picked at once go in from the bar; the ones already '
      'there are counted', (tester) async {
    final refs = await start(
      tester,
      desktop,
      lists: {
        ...three,
        'Other': [song(1)],
      },
    );
    await tap(tester, inside(side, 'Mix'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.text('Song 1'), kind: PointerDeviceKind.mouse);
    await tester.tap(find.text('Song 3'), kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await settle(tester);
    await tap(tester, find.text(t.playlist.addTo.title));
    await tap(tester, find.text('Other').last);
    expect(
      find.text(t.playlist.addTo.addedSome(count: 1, name: 'Other', there: 1)),
      findsOneWidget,
    );
    expect(
      container.read(playlistsProvider.notifier).find(refs.last)!.trackCount,
      2,
    );
    // 提示還在時又選了幾首：提示讓到動作列上面。
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.text('Song 2'), kind: PointerDeviceKind.mouse);
    await tester.tap(find.text('Song 3'), kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await settle(tester);
    expect(
      tester.getRect(find.text(t.playlist.undo)).bottom,
      lessThan(tester.getRect(find.byType(SelectionActionBar)).top),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text(t.search.selection.selected(count: 2)), findsNothing);
  }, variant: mac);

  testWidgets('phone: the picker rises as a sheet, and back leaves the page', (
    tester,
  ) async {
    await start(tester, phone, lists: three);
    await openLibrary(tester);
    await tap(tester, inside(library, 'Mix'));
    await tap(tester, find.byTooltip(t.queue.more).at(1));
    await tap(tester, find.text(t.playlist.addTo.title));
    expect(find.byType(PlaylistPicker), findsOneWidget);
    await tap(tester, find.text('Empty').last);
    expect(find.text(t.playlist.addTo.added(name: 'Empty')), findsOneWidget);

    // 系統返回：先離開編輯，再離開這一頁，停在音樂庫。
    await tap(tester, find.byTooltip(t.playlist.more).first);
    await tap(tester, find.text(t.playlist.arrange));
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text(t.playlist.removeShort), findsNothing);
    expect(page, findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(page, findsNothing);
    expect(library, findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('phone: hold a song to drag it', (tester) async {
    await start(tester, phone, lists: three);
    await openLibrary(tester);
    await tap(tester, inside(library, 'Mix'));
    final finger = await tester.startGesture(
      tester.getCenter(find.text('Song 1')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, 9));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await finger.up();
    await settle(tester);
    expect(songsShown(tester), ['Song 2', 'Song 1', 'Song 3']);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('sorted another way, nothing can be dragged; the order is kept '
      'per playlist', (tester) async {
    await start(
      tester,
      desktop,
      lists: {
        'Mix': [song(3), song(1), song(2)],
        'Other': [song(2), song(1)],
      },
    );
    await tap(tester, inside(side, 'Mix'));
    await tap(
      tester,
      find.byTooltip(t.playlist.sort.label(sort: t.playlist.sort.own)),
    );
    await tap(tester, find.text(t.playlist.sort.title));
    expect(songsShown(tester), ['Song 1', 'Song 2', 'Song 3']);
    await hover(tester, find.text('Song 1'));
    expect(find.byType(DragHandle), findsNothing);
    await tap(tester, inside(side, 'Other'));
    expect(songsShown(tester), ['Song 2', 'Song 1']);
    await hover(tester, find.text('Song 1'));
    expect(find.byType(DragHandle), findsOneWidget);
    await tap(tester, inside(side, 'Mix'));
    expect(songsShown(tester), ['Song 1', 'Song 2', 'Song 3']);
  }, variant: mac);

  testWidgets('add songs: a tap puts one in, another takes it out', (
    tester,
  ) async {
    await start(tester, desktop, lists: three, heard: [song(8), song(9)]);
    await tap(tester, inside(side, 'Mix'));
    await tap(tester, find.text(t.playlist.add));
    expect(find.text(t.playlist.addSongs.title(name: 'Mix')), findsOneWidget);
    final add = button(t.playlist.addSongs.add(title: 'Song 9'));
    final out = button(t.playlist.addSongs.takeOut(title: 'Song 9'));
    await tap(tester, add.first);
    expect(add, findsNothing);
    await tap(tester, out.first);
    expect(add, findsWidgets);
    await tap(tester, add.first);
    await tap(tester, find.text(t.playlist.done));
    expect(songsShown(tester), ['Song 1', 'Song 2', 'Song 3', 'Song 9']);
  }, variant: mac);

  testWidgets('a played playlist is a home shortcut under its name and cover '
      'of now', (tester) async {
    final [mix, _, _] = await start(tester, desktop, lists: three);
    container.read(listPlaysProvider.notifier).record(mix, title: 'Old name');
    await container.read(playlistsProvider.notifier).rename(mix, 'New name');
    await openLibrary(tester);
    await tap(tester, inside(side.first, 'New name'));
    await tap(tester, find.text(t.shell.nav.home).first);
    final tile = find.widgetWithText(ShortcutTile, 'New name');
    expect(tile, findsOneWidget);
    await tap(tester, inside(tile, 'New name'));
    expect(page, findsOneWidget);
    expect(container.read(playingSourceProvider), isNull);
    await container.read(playlistsProvider.notifier).delete(mix);
    await settle(tester);
    expect(library, findsOneWidget);
    await tap(tester, find.text(t.shell.nav.home).first);
    expect(find.byType(ShortcutTile), findsNothing);
  }, variant: mac);

  testWidgets('no playlist yet: the side covers pull in while naming, and Esc '
      'gives the button back', (tester) async {
    await start(tester, desktop, heard: [song(7), song(8), song(9)]);
    await openLibrary(tester);
    double left() =>
        tester.getCenter(find.byKey(const Key('empty-library-left'))).dx;
    final apart = left();
    await tester.tap(find.text(t.shell.library.create));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final midway = left();
    await settle(tester);
    expect(midway, inExclusiveRange(apart, left()));
    expect(left() - apart, moreOrLessEquals(26, epsilon: .1));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text(t.shell.library.create), findsOneWidget);
    expect(container.read(playlistsProvider), isEmpty);
  }, variant: mac);

  testWidgets('with reduced motion a removed row is just gone', (tester) async {
    await start(tester, desktop, lists: three, reduceMotion: true);
    await tap(tester, inside(side, 'Mix'));
    await rightClick(tester, find.text('Song 2'));
    await tester.tap(find.text(t.playlist.remove));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(songsShown(tester), ['Song 1', 'Song 3']);
    await settle(tester);
  }, variant: mac);

  group('a drag that is cut short', () {
    Future<TestGesture> lift(WidgetTester tester, String title) async {
      final finger = await tester.startGesture(
        tester.getCenter(inside(page, title)),
      );
      await tester.pump(const Duration(milliseconds: 400));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(0, 9));
        await tester.pump(const Duration(milliseconds: 20));
      }
      return finger;
    }

    Future<void> openOnPhone(WidgetTester tester) async {
      await openLibrary(tester);
      await tap(tester, inside(library, 'Mix'));
    }

    const ios = TargetPlatformVariant({TargetPlatform.iOS});

    testWidgets('by a song arriving leaves the playlist draggable', (
      tester,
    ) async {
      final [mix, ...] = await start(tester, phone, lists: three);
      await openOnPhone(tester);
      final finger = await lift(tester, 'Song 1');
      await container.read(playlistsProvider.notifier).add(mix, [song(9)]);
      await settle(tester);
      await finger.up();
      await settle(tester);
      await (await lift(tester, 'Song 1')).up();
      await settle(tester);
      expect(songsShown(tester).take(2), ['Song 2', 'Song 1']);
    }, variant: ios);

    testWidgets('by the system, then a removal, leaves it draggable', (
      tester,
    ) async {
      final [mix, ...] = await start(tester, phone, lists: three);
      await openOnPhone(tester);
      await (await lift(tester, 'Song 1')).cancel();
      await settle(tester);
      expect(songsShown(tester), ['Song 1', 'Song 2', 'Song 3']);
      await container.read(playlistsProvider.notifier).remove(mix, [
        song(3).ref,
      ]);
      await settle(tester);
      await (await lift(tester, 'Song 1')).up();
      await settle(tester);
      expect(songsShown(tester), ['Song 2', 'Song 1']);
    }, variant: ios);

    testWidgets('in the side bar by a playlist going away', (tester) async {
      final refs = await start(
        tester,
        desktop,
        lists: {
          for (final name in ['A', 'B', 'C', 'D']) name: [song(1)],
        },
      );
      Future<TestGesture> liftA() async {
        final mouse = await tester.startGesture(
          tester.getCenter(inside(side, 'A')),
          kind: PointerDeviceKind.mouse,
        );
        for (var i = 0; i < 10; i++) {
          await mouse.moveBy(const Offset(0, 6));
          await tester.pump(const Duration(milliseconds: 20));
        }
        return mouse;
      }

      final mouse = await liftA();
      await container.read(playlistsProvider.notifier).delete(refs.last);
      await settle(tester);
      expect(tester.takeException(), isNull);
      await mouse.up();
      await settle(tester);
      await (await liftA()).up();
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect([
        for (final p in container.read(playlistsProvider)!) p.name,
      ], isNot(['A', 'B', 'C']));
    }, variant: mac);
  });

  group('the keyboard is back where it was', () {
    /// 焦點所在的按鈕有沒有在 [finder] 裡（或就是它）。
    bool focusIn(WidgetTester tester, Finder finder) {
      final focus = FocusManager.instance.primaryFocus;
      if (focus is FocusScopeNode || focus?.context == null) return false;
      return find
          .descendant(
            of: finder,
            matching: find.byElementPredicate((e) => e == focus!.context),
          )
          .evaluate()
          .isNotEmpty;
    }

    Future<void> renameTo(WidgetTester tester, Finder where, String? to) async {
      await rightClick(tester, inside(where, 'Mix').first);
      await tap(tester, find.text(t.shell.library.rename));
      if (to == null) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      } else {
        await tester.enterText(
          find.descendant(of: where, matching: find.byType(TextField)),
          to,
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
      }
      await settle(tester);
    }

    for (final layout in LibraryLayout.values) {
      testWidgets('after renaming in the library (${layout.name})', (
        tester,
      ) async {
        await start(tester, desktop, lists: three);
        await container.read(libraryLayoutProvider(false).notifier).set(layout);
        // 照名稱排：改完名那一張會換位置。
        await container
            .read(librarySortProvider.notifier)
            .set(LibrarySort.name);
        await openLibrary(tester);
        final grid = find.descendant(
          of: library,
          matching: find.byType(SliverGrid),
        );
        Finder shown(String name) => find.ancestor(
          of: inside(library, name),
          matching: find.byWidgetPredicate(
            (w) => w.key is ValueKey<LocalPlaylistRef>,
          ),
        );
        expect(grid, findsOneWidget);
        await renameTo(tester, library, null);
        expect(focusIn(tester, shown('Mix')), isTrue);
        await renameTo(tester, library, 'A mix');
        expect(focusIn(tester, shown('A mix')), isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(tester);
        expect(page, findsOneWidget);
      }, variant: mac);
    }

    testWidgets('after Esc on a new one in the side bar', (tester) async {
      await start(tester, desktop, lists: three);
      final add = find.descendant(
        of: side,
        matching: find.byTooltip(t.shell.library.create),
      );
      await tap(tester, add);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(container.read(playlistsProvider), hasLength(3));
      expect(focusIn(tester, add), isTrue);
    }, variant: mac);

    testWidgets('after rows move in the side bar', (tester) async {
      final [_, long, _] = await start(tester, desktop, lists: three);
      await renameTo(tester, side, null);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await settle(tester);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      expect(container.read(playlistsProvider)!.last.name, 'Mix');
      await container.read(playlistsProvider.notifier).delete(long);
      await settle(tester);
      expect(
        focusIn(
          tester,
          find.ancestor(
            of: inside(side, 'Mix'),
            matching: find.byType(ShellButton),
          ),
        ),
        isTrue,
      );
    }, variant: mac);

    for (final (name, where) in [('library', library), ('side bar', side)]) {
      testWidgets('but Tab out of the field moves on ($name)', (tester) async {
        await start(tester, desktop, lists: three);
        await openLibrary(tester);
        await rightClick(tester, inside(where, 'Mix'));
        await tap(tester, find.text(t.shell.library.rename));
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await settle(tester);
        expect(find.byType(NameField), findsNothing);
        expect(
          FocusManager.instance.primaryFocus,
          isNot(isA<FocusScopeNode>()),
        );
        expect(
          focusIn(
            tester,
            find.ancestor(
              of: inside(where, 'Mix'),
              matching: find.byType(ShellButton),
            ),
          ),
          isFalse,
        );
      }, variant: mac);
    }
  });

  group('add songs', () {
    Future<void> open(WidgetTester tester, {AppError? fails}) async {
      await start(
        tester,
        desktop,
        lists: three,
        heard: [song(21)],
        searchFails: fails,
      );
      await tap(tester, inside(side, 'Empty'));
      await tap(tester, find.text(t.playlist.add));
    }

    final results = find.byType(AddSongRow);
    List<String> found(WidgetTester tester) => [
      for (final row in tester.widgetList<AddSongRow>(
        find.descendant(of: find.byType(Glass), matching: results),
      ))
        row.track.title,
    ];

    testWidgets('typing asks the sources once, after a pause', (tester) async {
      await open(tester);
      final box = find.descendant(
        of: find.byType(Glass),
        matching: find.byType(TextField),
      );
      for (final text in ['l', 'lo', 'lofi']) {
        await tester.enterText(box.last, text);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(asked, isEmpty);
      await settle(tester);
      expect(asked, ['lofi']);
      expect(found(tester), ['Found 1', 'A video in parts']);

      // 分 P 影片加進去的是每一個分 P，拿掉也是。
      final empty = container.read(playlistsProvider)!.last.ref;
      int count() =>
          container.read(playlistsProvider.notifier).find(empty)!.trackCount;
      await tap(
        tester,
        button(t.playlist.addSongs.add(title: 'A video in parts')).first,
      );
      expect(count(), 3);
      await tap(
        tester,
        button(t.playlist.addSongs.takeOut(title: 'A video in parts')).first,
      );
      expect(count(), 0);
    }, variant: mac);

    testWidgets('offline it looks through what was heard and saved', (
      tester,
    ) async {
      await open(tester, fails: const NetworkError());
      final box = find.descendant(
        of: find.byType(Glass),
        matching: find.byType(TextField),
      );
      await tester.enterText(box.last, 'song 2');
      await settle(tester);
      expect(find.text(t.playlist.addSongs.offline), findsOneWidget);
      expect(found(tester), ['Song 21', 'Song 2']);
    }, variant: mac);
  });
}

Track song(int i, {String source = 'one'}) => Track(
  ref: TrackRef(pluginId: source, trackId: '$i'),
  title: 'Song $i',
  author: 'Artist $i',
  duration: Duration(seconds: 200 + i),
);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _NoCharts extends Charts {
  @override
  ChartsState build() => const ChartsState();
  @override
  Future<void> refreshStale() async {}
}

class _NoRecommendations extends Recommendations {
  @override
  RecommendationsState build() => const RecommendationsState();
  @override
  Future<void> refreshStale() async {}
}

class _SilentPlayback extends Playback {
  @override
  PlaybackState? build() => null;
  @override
  void preloadNext(Track? track) {}
}

class _FakeQueue extends QueueController {
  _FakeQueue(this.temporary);

  final List<String> temporary;

  @override
  Queue build() => Queue.empty;
  @override
  Future<void> playTemporarily(Track track) async =>
      temporary.add(track.ref.trackId);
}

class _FakeSearch extends Search {
  _FakeSearch(this.manifest, this.fails, this.asked);

  final PluginManifest manifest;
  final AppError? fails;
  final List<String> asked;

  @override
  Future<void> search(String query) async {
    asked.add(query);
    state = SearchState(
      query: query,
      sources: [
        SourceResults(
          manifest: manifest,
          error: fails,
          isEnd: true,
          pages: [
            if (fails == null)
              [
                const Track(
                  ref: TrackRef(pluginId: 'one', trackId: 'f1'),
                  title: 'Found 1',
                  author: 'A',
                ),
                const Track(
                  ref: TrackRef(pluginId: 'one', trackId: 'f2'),
                  title: 'A video in parts',
                  author: 'A',
                  partCount: 3,
                ),
              ],
          ],
        ),
      ],
    );
  }
}
