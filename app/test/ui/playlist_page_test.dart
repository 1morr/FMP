import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/library/playlist_sort.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/cover_hero.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:fmp/ui/playlist/playlist_header.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/ui/playlist/recommended_page.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_mix.dart';
import '../support/motion.dart' as motion;

/// 推薦歌單那一排、看全部與歌單頁（決定 0170、0172）。讀歌單與播放換成假的，它們
/// 自己的測試在 `test/remote_playlists/`。
void main() {
  const phone = Size(390, 844);
  const desktop = Size(1440, 900);
  const huge = Size(2560, 1440);

  late Directory logDir;
  late Log log;
  late PluginHost host;
  late _FakeReader reader;
  late _FakeRecommendations recommendations;
  late List<String> played;
  late _FakeNetwork network;
  late List<String> temporary;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    logDir = Directory.systemTemp.createTempSync('fmp_playlist_page_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    host = PluginHost(
      bundles: [
        for (final id in ['one', 'two'])
          PluginBundle(
            manifest: jsonEncode({
              'id': id,
              'name': id.toUpperCase(),
              'version': '1.0.0',
              'capabilities': ['recommendedPlaylists', 'readPlaylist'],
              'domains': ['api.$id.example.com'],
            }),
            code: '',
          ),
      ],
      log: log,
    );
    played = [];
    network = _FakeNetwork();
    temporary = [];
  });
  tearDown(() async {
    LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale);
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  RemotePlaylist playlist(int i, {String source = 'one', int? count = 98}) =>
      RemotePlaylist(
        ref: RemotePlaylistRef(pluginId: source, playlistId: 'p$i'),
        title: 'Playlist $i',
        author: 'Maker $i',
        trackCount: count,
      );

  Track song(int i) => Track(
    ref: TrackRef(pluginId: 'one', trackId: '$i'),
    title: 'Song ${'$i'.padLeft(3, '0')}',
    author: 'Artist ${9 - i % 10}',
    duration: Duration(seconds: 300 - i),
  );
  List<Track> songs(int n) => [for (var i = 0; i < n; i++) song(i)];

  RemotePlaylistState read(
    int n, {
    int? total,
    int missing = 0,
    bool atEnd = true,
    bool stopped = false,
    AppError? error,
    bool loading = false,
  }) => RemotePlaylistState(
    playlist: playlist(0, count: total ?? n + missing),
    tracks: songs(n),
    unavailableCount: missing,
    atEnd: atEnd,
    stoppedEarly: stopped,
    error: error,
    loading: loading,
  );

  Future<void> start(
    WidgetTester tester,
    Size size, {
    RemotePlaylistState? state,
    int count = 12,
    bool reduceMotion = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (reduceMotion) motion.reduceMotion(tester);
    reader = _FakeReader(state ?? read(98));
    recommendations = _FakeRecommendations(
      RecommendationsState(
        sources: [
          for (final plugin in host.plugins)
            SourceRecommendations(
              manifest: plugin.manifest,
              recommended: RecommendedPlaylists(
                fetchedAt: DateTime(2026),
                playlists: [
                  for (var i = 0; i < count; i++)
                    playlist(i, source: plugin.manifest.id),
                ],
              ),
            ),
        ],
      ),
    );
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          pluginHostProvider.overrideWith((_) => host),
          networkCheckProvider.overrideWithValue(network),
          ...withoutMix,
          chartsProvider.overrideWith(_NoCharts.new),
          recommendationsProvider.overrideWith(() => recommendations),
          remotePlaylistProvider.overrideWith2(
            (_) => reader = _FakeReader(reader._state),
          ),
          playRemotePlaylistProvider.overrideWith(
            (ref) => _FakePlay(ref, played),
          ),
          playbackProvider.overrideWith(_SilentPlayback.new),
          queueProvider.overrideWith(() => _FakeQueue(temporary)),
        ],
      ),
    );
    await _settle(tester);
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(FmpApp)));

  // 捷徑上也有同一張。
  final first = find
      .descendant(of: find.byType(CoverCard), matching: find.text('Playlist 0'))
      .first;
  Future<void> open(WidgetTester tester) async {
    // 字很大、視窗很矮時，那一排在畫面外。
    if (first.hitTestable().evaluate().isEmpty) {
      await Scrollable.ensureVisible(tester.element(first), alignment: .5);
      await _settle(tester);
    }
    await tester.tap(first);
    await _settle(tester);
    expect(find.byType(PlaylistView), findsOneWidget);
  }

  List<String> shown(WidgetTester tester) => [
    for (final row in tester.widgetList<TrackRow>(find.byType(TrackRow)))
      row.track.title,
  ];

  group('a shortcut to a playlist', () {
    const mine = RemotePlaylistRef(pluginId: 'one', playlistId: 'mine');
    final tile = find.ancestor(
      of: find.text('Mine'),
      matching: find.byType(ShortcutTile),
    );

    /// 首頁有它的捷徑。
    Future<void> startWithTile(WidgetTester tester) async {
      await start(
        tester,
        desktop,
        state: const RemotePlaylistState(loading: true),
      );
      containerOf(tester)
          .read(listPlaysProvider.notifier)
          .record(mine, title: 'Mine');
      await tester.tap(find.text('音樂庫').first);
      await _settle(tester);
      await tester.tap(find.text('首頁').first);
      await _settle(tester);
      expect(tile, findsOneWidget);
    }

    for (final (what, state, stays) in [
      ('gone', const RemotePlaylistState(error: NotFound()), false),
      ('gone, with an old copy', read(5, error: const NotFound()), false),
      (
        'missing only its next page',
        read(5, atEnd: false, error: const NotFound()),
        true,
      ),
      ('offline', const RemotePlaylistState(error: NetworkError()), true),
      ('broken', const RemotePlaylistState(error: ParseFailure()), true),
    ]) {
      testMac('$what: it ${stays ? 'stays' : 'is not there any more'}', (
        tester,
      ) async {
        await startWithTile(tester);
        await tester.tap(tile);
        await _settle(tester);
        reader.set(state);
        await _settle(tester);
        await tester.tap(find.byTooltip('返回'));
        await _settle(tester);
        expect(tile, stays ? findsOneWidget : findsNothing);
        expect(
          containerOf(tester).read(listPlaysProvider),
          hasLength(stays ? 1 : 0),
        );
      });
    }

    for (final (what, failure, stays) in [
      ('gone', (error: const NotFound(), queued: 0), false),
      ('offline', (error: const NetworkError(), queued: 0), true),
      ('cut short', (error: const NotFound(), queued: 5), true),
    ]) {
      testMac('played from the tile and $what: it '
          '${stays ? 'stays' : 'is not there any more'}', (tester) async {
        _FakePlay.failure = failure;
        addTearDown(() => _FakePlay.failure = null);
        await startWithTile(tester);
        tester.widget<ShortcutTile>(tile).onPlay();
        await _settle(tester);
        expect(played, ['mine']);
        expect(tile, stays ? findsOneWidget : findsNothing);
      });
    }
  });

  group('the row on the home page', () {
    testMac('takes one from each source in turn; its title opens them all', (
      tester,
    ) async {
      await start(tester, desktop);
      final cards = tester.widgetList<CoverCard>(find.byType(CoverCard));
      expect(cards.take(4).map((c) => c.pluginId), [
        'one',
        'two',
        'one',
        'two',
      ]);
      expect(find.text('98 首'), findsWidgets);
      await tester.tap(find.text('推薦歌單'));
      await _settle(tester);
      expect(find.byType(RecommendedPage), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(find.byType(RecommendedPage), findsNothing);
    });

    testMac('is not there with nothing to show', (tester) async {
      await start(tester, desktop, count: 0);
      expect(find.text('推薦歌單'), findsNothing);
    });

    testMac('the play button only appears under the mouse or the keyboard', (
      tester,
    ) async {
      await start(tester, desktop);
      final card = find.byType(CoverCard).first;
      final button = find.descendant(of: card, matching: find.byTooltip('播放'));
      double opacity() => tester
          .widget<FadeTransition>(
            find
                .ancestor(of: button, matching: find.byType(FadeTransition))
                .first,
          )
          .opacity
          .value;
      expect(opacity(), 0);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      await mouse.moveTo(tester.getCenter(card));
      await _settle(tester);
      expect(opacity(), 1);
      await tester.tap(button);
      expect(played, ['p0']);
      expect(find.byType(PlaylistView), findsNothing);
      await mouse.moveTo(Offset.zero);
      await _settle(tester);
      expect(opacity(), 0);
    });

    testMac('the focus ring around a card is not cut off', (tester) async {
      await start(tester, desktop);
      final card = tester.renderObject<RenderBox>(find.byType(CoverCard).first);
      final ring = (Offset.zero & card.size).inflate(
        FocusRing.offset + FocusRing.width,
      );
      RenderObject child = card;
      for (var at = card.parent; at != null; child = at, at = at.parent) {
        final clip = at.describeApproximatePaintClip(child);
        if (clip == null) continue;
        final seen = MatrixUtils.transformRect(card.getTransformTo(at), ring);
        expect(clip.top, lessThanOrEqualTo(seen.top), reason: '$at');
        expect(clip.bottom, greaterThanOrEqualTo(seen.bottom), reason: '$at');
      }
    });

    testMac('playing one without songs says so', (tester) async {
      await start(tester, desktop);
      _FakePlay.failure = (error: null, queued: 0);
      addTearDown(() => _FakePlay.failure = null);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer();
      final card = find.byType(CoverCard).first;
      await mouse.moveTo(tester.getCenter(card));
      await _settle(tester);
      await tester.tap(
        find.descendant(of: card, matching: find.byTooltip('播放')),
      );
      await _settle(tester);
      expect(find.text('播不了「Playlist 0」。這張歌單沒有歌。'), findsOneWidget);
    });

    testWidgets('on a phone there is no play button', (tester) async {
      await start(tester, phone);
      await tester.tapAt(
        tester.getTopLeft(find.byType(CoverCard).first) +
            const Offset(130, 130),
      );
      await _settle(tester);
      expect(played, isEmpty);
      expect(find.byType(PlaylistView), findsOneWidget);
    });

    testMac('the one that is playing shows the equalizer', (tester) async {
      await start(tester, desktop);
      final container = containerOf(tester);
      container
          .read(queueSourceProvider.notifier)
          .set(QueueSource(playlist(0).ref, const {0}));
      container.read(queueProvider.notifier).state = Queue.empty.add([song(1)]);
      (container.read(playbackProvider.notifier) as _SilentPlayback).playing(
        song(1),
      );
      await _settle(tester);
      expect(
        find.descendant(
          of: find.byType(CoverCard).first,
          matching: find.byType(Equalizer),
        ),
        findsOneWidget,
      );
    });
  });

  group('opening one', () {
    testMac('the cover flies to the header; back, home is where it was', (
      tester,
    ) async {
      await start(tester, desktop);
      final card = find.byType(CoverCard).first;
      final from = tester.getRect(
        find.descendant(of: card, matching: find.byType(CoverHero)),
      );
      await tester.tap(first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final flying = find.byWidgetPredicate(
        (w) => w is FittedBox && w.child is! Text,
      );
      final midway = tester.getRect(flying.first);
      await _settle(tester);
      final to = tester.getRect(
        find.descendant(
          of: find.byType(PlaylistView),
          matching: find.byType(CoverHero),
        ),
      );
      expect(to.width, 176);
      expect(midway.top, inExclusiveRange(to.top, from.top));
      expect(
        midway.width,
        inExclusiveRange(
          from.width < to.width ? from.width : to.width,
          from.width < to.width ? to.width : from.width,
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(find.byType(PlaylistView), findsNothing);
      expect(
        tester.getRect(
          find.descendant(of: card, matching: find.byType(CoverHero)),
        ),
        from,
      );
    });

    testMac('with reduced motion it just changes', (tester) async {
      await start(tester, desktop, reduceMotion: true);
      await tester.tap(first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      final cover = find.descendant(
        of: find.byType(PlaylistView),
        matching: find.byType(CoverHero),
      );
      expect(tester.getSize(cover).width, 176);
      expect(opacityAbove(tester, cover), 1);
    });

    testMac('home keeps its scroll position', (tester) async {
      await start(tester, const Size(1280, 500));
      final list = find.descendant(
        of: find.byType(HomePage),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axis == Axis.vertical,
        ),
      );
      final position = tester.state<ScrollableState>(list.first).position;
      position.jumpTo(80);
      await tester.pump();
      final before = position.pixels;
      await tester.tap(first, warnIfMissed: false);
      await _settle(tester);
      await tester.tap(find.byTooltip('返回'));
      await _settle(tester);
      expect(position.pixels, before);
    });

    testMac('pressing the tab again goes back to it', (tester) async {
      await start(tester, desktop);
      await open(tester);
      await tester.tap(find.text('首頁').hitTestable().first);
      await _settle(tester);
      expect(find.byType(PlaylistView), findsNothing);
      expect(find.byType(HomePage), findsOneWidget);
    });
  });

  group('the page', () {
    testMac('says how many there are and how many cannot be heard', (
      tester,
    ) async {
      await start(tester, desktop, state: read(95, missing: 3));
      await open(tester);
      expect(find.text('98 首，3 首無法播放'), findsOneWidget);
    });

    testMac('only says what was read when the numbers do not add up', (
      tester,
    ) async {
      await start(tester, desktop, state: read(95, total: 98));
      await open(tester);
      expect(find.text('95 首'), findsOneWidget);
    });

    testMac('songs that need membership are marked, counted apart, and can '
        'still be pressed', (tester) async {
      final semantics = tester.ensureSemantics();
      await start(
        tester,
        desktop,
        state: RemotePlaylistState(
          playlist: playlist(0, count: 53),
          tracks: [
            for (final (i, track) in songs(50).indexed)
              Track(
                ref: track.ref,
                title: track.title,
                author: track.author,
                duration: track.duration,
                access: switch (i) {
                  1 => TrackAccess.purchase,
                  < 4 => TrackAccess.membership,
                  _ => null,
                },
              ),
          ],
          unavailableCount: 3,
          atEnd: true,
        ),
      );
      await open(tester);
      expect(find.text('53 首，7 首現在無法播放'), findsOneWidget);
      final row = find.widgetWithText(TrackRow, 'Song 000');
      expect(
        find.descendant(of: row, matching: find.text('需會員')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel(RegExp('要會員才聽得到')), findsWidgets);
      // 標在作者後面，歌名和別列一樣深、一樣寬。
      expect(
        tester
            .getTopLeft(find.descendant(of: row, matching: find.text('需會員')))
            .dx,
        greaterThan(tester.getTopRight(find.text('Artist 9').first).dx),
      );
      expect(
        tester.getTopLeft(find.text('Artist 9').first).dx,
        tester.getTopLeft(find.text('Artist 5').first).dx,
      );
      Text title(String text) => tester.widget<Text>(find.text(text));
      expect(title('Song 000').style, title('Song 004').style);
      await tester.tap(find.text('Song 000'));
      await _settle(tester);
      expect(temporary, ['0']);
      semantics.dispose();
    });

    testMac('when every song needs membership both play buttons are off and '
        'the header says why', (tester) async {
      await start(
        tester,
        desktop,
        state: RemotePlaylistState(
          playlist: playlist(0, count: 5),
          tracks: [
            for (final track in songs(5))
              Track(
                ref: track.ref,
                title: track.title,
                author: track.author,
                access: TrackAccess.membership,
              ),
          ],
          atEnd: true,
        ),
      );
      await open(tester);
      expect(find.text('5 首，全部要會員或購買才聽得到'), findsOneWidget);
      await tester.tap(find.text('播放全部'));
      await tester.tap(find.text('隨機播放'));
      expect(played, isEmpty);
    });

    testWidgets('on a phone a badge does not take room from the title', (
      tester,
    ) async {
      Track named(int i, TrackAccess? access) => Track(
        ref: TrackRef(pluginId: 'one', trackId: '$i'),
        title: 'A title long enough to need more than one line on a phone $i',
        author: 'Artist $i',
        duration: const Duration(minutes: 3),
        access: access,
      );
      await start(
        tester,
        phone,
        state: RemotePlaylistState(
          playlist: playlist(0, count: 4),
          tracks: [
            named(0, null),
            for (final (i, access) in TrackAccess.values.indexed)
              named(i + 1, access),
          ],
          atEnd: true,
        ),
      );
      await open(tester);
      double width(int i) =>
          tester.getSize(find.textContaining('on a phone $i')).width;
      expect([width(1), width(2), width(3)], everyElement(width(0)));
      for (final text in ['需會員', '需付費', '無法播放']) {
        expect(find.text(text), findsOneWidget);
      }
      final colors = tester.element(find.byType(PlaylistView)).fmpColors;
      Color? ink(int i) => tester
          .widget<Text>(find.textContaining('on a phone $i'))
          .style!
          .color;
      expect(
        [ink(1), ink(2), ink(3)],
        [colors.label, colors.label, colors.label2],
      );
    });

    for (final (locale, label, reason) in [
      (AppLocale.zhTw, '無法播放', 'ONE沒有提供播放，可能要登入或沒有版權'),
      (AppLocale.zhCn, '无法播放', 'ONE没有提供播放，可能要登录或没有版权'),
      (
        AppLocale.en,
        "Can't be played",
        "ONE doesn't offer playback. It may need sign-in or lack the rights",
      ),
    ]) {
      testMac('a song the source does not offer says why under the pointer and '
          'to a screen reader (${locale.languageTag})', (tester) async {
        final semantics = tester.ensureSemantics();
        await start(
          tester,
          desktop,
          state: RemotePlaylistState(
            playlist: playlist(0, count: 1),
            tracks: const [
              Track(
                ref: TrackRef(pluginId: 'one', trackId: '1'),
                title: 'Song',
                author: 'Artist',
                duration: Duration(minutes: 3),
                access: TrackAccess.unavailable,
              ),
            ],
            atEnd: true,
          ),
        );
        await open(tester);
        LocaleSettings.setLocaleSync(locale);
        await _settle(tester);
        final badge = find.text(label);
        expect(find.text(reason), findsNothing);
        expect(find.bySemanticsLabel(RegExp('$label, |$label，')), findsWidgets);
        expect(find.bySemanticsLabel(RegExp(reason)), findsWidgets);
        final pointer = TestPointer(9, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(pointer.hover(tester.getCenter(badge)));
        await tester.pump(const Duration(seconds: 1));
        await _settle(tester);
        expect(find.text(reason), findsOneWidget);
        semantics.dispose();
      });
    }

    test('badges and dimmed titles have a contrast of 4.5', () {
      for (final brightness in Brightness.values) {
        final c = FmpColors.of(brightness);
        for (final on in [c.bg, c.cellHover]) {
          expect(_contrast(c.label2, on), greaterThanOrEqualTo(4.5));
          expect(_contrast(c.paid, on), greaterThanOrEqualTo(4.5));
        }
        expect(_contrast(c.memberInk, c.member), greaterThanOrEqualTo(4.5));
      }
    });

    testMac('Tab goes through the header and on to the back button', (
      tester,
    ) async {
      await start(tester, desktop);
      await open(tester);
      final seen = <String>[];
      for (var i = 0; i < 14; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await _settle(tester);
        final at = FocusManager.instance.primaryFocus!.context!;
        String? tip;
        at.visitAncestorElements((e) {
          if (e.widget case Tooltip(:final message?)) tip = message;
          return tip == null && e.widget is! PlaylistView;
        });
        if (tip != null) seen.add(tip!);
        if (tip == '返回') break;
      }
      expect(seen, containsAllInOrder(['在歌單裡找', '排序：歌單的順序', '返回']));
      expect(seen.where((s) => s == '在歌單裡找'), hasLength(1));
    });

    testMac('finding is a button that opens a field; Escape clears it and '
        'leaves it, then goes back', (tester) async {
      final semantics = tester.ensureSemantics();
      await start(tester, desktop);
      await open(tester);
      expect(_findField, findsNothing);
      expect(
        tester.getSemantics(find.bySemanticsLabel('在歌單裡找')),
        isSemantics(
          label: '在歌單裡找',
          isButton: true,
          hasTapAction: true,
          isFocusable: true,
        ),
      );
      await tester.tap(find.byTooltip('在歌單裡找'));
      await _settle(tester);
      expect(tester.widget<TextField>(_findField).focusNode!.hasFocus, isTrue);
      await tester.enterText(_findField, 'song 04');
      await _settle(tester);
      expect(shown(tester), hasLength(10));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(find.byType(PlaylistView), findsOneWidget);
      expect(_findField, findsNothing);
      expect(shown(tester).first, 'Song 000');
      // 在清除鈕上也一樣。
      await tester.tap(find.byTooltip('在歌單裡找'));
      await _settle(tester);
      await tester.enterText(_findField, 'song 04');
      await _settle(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await _settle(tester);
      expect(tester.widget<TextField>(_findField).focusNode!.hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(find.byType(PlaylistView), findsOneWidget);
      expect(_findField, findsNothing);
      // 焦點留在圓鈕上，Enter 再打開。
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(tester);
      expect(_findField, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(find.byType(PlaylistView), findsNothing);
      semantics.dispose();
    });

    for (final (name, access, missing, text) in [
      ('one kind', 'mm--', 0, '4 首，2 首要會員'),
      ('two kinds', 'mmp-', 0, '4 首，2 首要會員，1 首要購買'),
      ('unavailable and gone are one kind', 'mu--', 1, '5 首，1 首要會員，2 首無法播放'),
      ('three kinds', 'mpu-', 1, '5 首，4 首現在無法播放'),
      ('all paid', 'mmp', 1, '4 首，全部要會員或購買才聽得到'),
      ('all, mostly membership', 'mmmpu', 0, '5 首，現在都無法播放，多半要會員'),
      ('all, half membership', 'mmuu', 0, '4 首，現在都無法播放，可能要登入或沒有版權'),
    ]) {
      testMac('the header counts what cannot be heard: $name', (tester) async {
        await start(
          tester,
          desktop,
          state: RemotePlaylistState(
            playlist: playlist(0, count: access.length + missing),
            tracks: [
              for (final (i, track) in songs(access.length).indexed)
                Track(
                  ref: track.ref,
                  title: track.title,
                  author: track.author,
                  access: switch (access[i]) {
                    'm' => TrackAccess.membership,
                    'p' => TrackAccess.purchase,
                    'u' => TrackAccess.unavailable,
                    _ => null,
                  },
                ),
            ],
            unavailableCount: missing,
            atEnd: true,
          ),
        );
        await open(tester);
        expect(find.text(text), findsOneWidget);
        final unavailable = access.split('').where((a) => a == 'u').length;
        expect(find.text('無法播放'), findsNWidgets(unavailable));
      });
    }

    testMac('one that is too long says so at the end', (tester) async {
      await start(
        tester,
        desktop,
        state: read(40, total: 12000, stopped: true),
      );
      await open(tester);
      final list = find.byType(CustomScrollView).last;
      await tester.drag(list, const Offset(0, -4000));
      await _settle(tester);
      expect(find.text('這張歌單太長，只列出前面的 40 首'), findsOneWidget);
    });

    testMac('play all, shuffle, and one click for a song', (tester) async {
      await start(tester, desktop);
      await open(tester);
      await tester.tap(find.text('播放全部'));
      await tester.tap(find.text('隨機播放'));
      expect(played, ['p0', 'p0 shuffled']);
      await _settle(tester);
      await tester.tap(find.text('Song 003'));
      await tester.idle();
      await _settle(tester);
      expect(temporary, ['3']);
    });

    testMac('asks for more near the end, not before', (tester) async {
      await start(tester, desktop, state: read(100, total: 300, atEnd: false));
      await open(tester);
      expect(reader.reads, 0);
      expect(find.text('300 首'), findsOneWidget);
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -6000),
      );
      await _settle(tester);
      expect(reader.reads, greaterThan(0));
    });

    testMac('asks for more when the first page does not fill the window', (
      tester,
    ) async {
      await start(tester, desktop, state: read(3, total: 300, atEnd: false));
      await open(tester);
      expect(reader.reads, greaterThan(0));
    });

    testMac('finding a song reads the rest and filters', (tester) async {
      await start(tester, desktop, state: read(100, total: 300, atEnd: false));
      await open(tester);
      await tester.tap(find.byTooltip('在歌單裡找'));
      await _settle(tester);
      await tester.enterText(_findField, 'song 04');
      await _settle(tester);
      expect(reader.readsAll, 1);
      expect(shown(tester), [for (var i = 40; i < 50; i++) 'Song 0$i']);
      reader.set(read(300));
      await tester.enterText(_findField, 'nowhere');
      await _settle(tester);
      expect(find.text('找不到「nowhere」'), findsOneWidget);
      await tester.tap(find.text('清除，重新搜尋'));
      await _settle(tester);
      expect(shown(tester).first, 'Song 000');
    });

    testMac('sorting is remembered for this playlist', (tester) async {
      await start(tester, desktop, state: read(30));
      await open(tester);
      await tester.tap(find.byTooltip('排序：歌單的順序'));
      await _settle(tester);
      await tester.tap(find.text('長度'));
      await _settle(tester);
      expect(shown(tester).first, 'Song 029');
      await tester.tap(find.byTooltip('返回'));
      await _settle(tester);
      await open(tester);
      expect(shown(tester).first, 'Song 029');
      expect(containerOf(tester).read(playlistSortsProvider), {
        'one/p0': PlaylistSort.duration,
      });
    });

    testMac('while the first page is read there are placeholders', (
      tester,
    ) async {
      await start(
        tester,
        desktop,
        state: const RemotePlaylistState(loading: true),
      );
      await open(tester);
      // 名稱與首數推薦裡就有。
      expect(find.text('Playlist 0'), findsWidgets);
      expect(find.text('98 首'), findsWidgets);
      expect(find.byType(TrackRow), findsNothing);
      reader.set(read(98));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final row = find.byType(TrackRow).first;
      expect(
        tester
            .widget<SliverFadeTransition>(
              find.ancestor(
                of: row,
                matching: find.byType(SliverFadeTransition),
              ),
            )
            .opacity
            .value,
        inExclusiveRange(0, 1),
      );
    });

    for (final (what, error, text) in [
      ('no network', const NetworkError(), '沒有網路'),
      ('rate limited', const RateLimited(), '請求太頻繁，被 ONE 限流。'),
      ('gone', const NotFound(), '找不到這張歌單'),
      ('broken', const ParseFailure(), '這張歌單打不開'),
    ]) {
      testMac('$what and nothing saved: says so and retries', (tester) async {
        await start(tester, desktop, state: RemotePlaylistState(error: error));
        await open(tester);
        expect(find.text(text), findsOneWidget);
        expect(find.text('播放全部'), findsNothing);
        await tester.tap(find.text('重試'));
        expect(reader.reads, 1);
      });
    }

    for (final (online, text) in [(true, '連不上 ONE'), (false, '沒有網路')]) {
      testMac('no answer from its source, the others '
          '${online ? 'answer' : 'do not either'}: $text', (tester) async {
        network.up = {if (online) 'api.two.example.com'};
        await start(
          tester,
          desktop,
          state: const RemotePlaylistState(error: NetworkError()),
        );
        await open(tester);
        expect(find.text(text), findsOneWidget);
      });
    }

    testMac('no network with a saved one: the songs stay, one line says so', (
      tester,
    ) async {
      await start(
        tester,
        desktop,
        state: read(98, error: const NetworkError()),
      );
      await open(tester);
      expect(find.text('沒有網路'), findsOneWidget);
      expect(find.text('Song 000'), findsOneWidget);
      await tester.tap(find.text('重試'));
      expect(reader.refreshes, 1);
    });

    testMac('an empty one has no buttons', (tester) async {
      await start(tester, desktop, state: read(0, total: 0));
      await open(tester);
      expect(find.text('0 首'), findsOneWidget);
      expect(find.text('播放全部'), findsNothing);
    });

    testMac('scrolled away, the name and play stay on top', (tester) async {
      await start(tester, desktop);
      await open(tester);
      final play = find.byTooltip('播放全部');
      expect(play.hitTestable(), findsNothing);
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -900),
      );
      await _settle(tester);
      await tester.tap(play);
      expect(played, ['p0']);
    });

    testMac('very wide: the header stays on the left', (tester) async {
      await start(tester, huge);
      await open(tester);
      final cover = find.descendant(
        of: find.byType(PlaylistView),
        matching: find.byType(CoverHero),
      );
      expect(tester.getSize(cover).width, 320);
      final before = tester.getRect(cover);
      await tester.drag(
        find.byType(CustomScrollView).last,
        const Offset(0, -900),
      );
      await _settle(tester);
      expect(tester.getRect(cover), before);
    });

    testWidgets('on a phone finding and sorting are behind one button', (
      tester,
    ) async {
      await start(tester, phone, state: read(30));
      await open(tester);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.byTooltip('更多').first);
      await _settle(tester);
      await tester.tap(find.text('在歌單裡找'));
      await _settle(tester);
      await tester.enterText(find.byType(TextField), '012');
      await _settle(tester);
      expect(shown(tester), ['Song 012']);
    });

    for (final size in [phone, const Size(720, 560), desktop, huge]) {
      testMac('nothing overflows at ${size.width}x${size.height} with '
          'large text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.9;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await start(tester, size, state: read(30, missing: 3));
        await open(tester);
        expect(tester.takeException(), isNull);
      });
    }

    testMac('ten thousand songs only build what is seen', (tester) async {
      await start(tester, desktop, state: read(10000));
      await open(tester);
      expect(find.byType(TrackRow).evaluate().length, lessThan(40));
    });

    testMac('the keyboard reaches songs that are not built yet', (
      tester,
    ) async {
      await start(tester, desktop, state: read(200));
      await open(tester);
      await tester.tap(find.text('Song 001'), kind: PointerDeviceKind.mouse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(find.text('Song 002'), kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      for (var i = 0; i < 40; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      await _settle(tester);
      expect(find.text('Song 042').hitTestable(), findsOneWidget);
      temporary.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(temporary, ['42']);
    });
  });
}

final _findField = find.descendant(
  of: find.byType(PlaylistFindField),
  matching: find.byType(TextField),
);

void testMac(String description, WidgetTesterCallback body) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.macOS),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

double opacityAbove(WidgetTester tester, Finder finder) => tester
    .widgetList<FadeTransition>(
      find.ancestor(of: finder, matching: find.byType(FadeTransition)),
    )
    .fold(1.0, (value, fade) => value * fade.opacity.value);

/// 連得到的只有 [up] 裡的主機。
class _FakeNetwork extends NetworkCheck {
  Set<String> up = {};

  @override
  Future<bool> reaches(String host) async => up.contains(host);
}

class _NoCharts extends Charts {
  @override
  ChartsState build() => const ChartsState();
  @override
  Future<void> refreshStale() async {}
}

class _FakeRecommendations extends Recommendations {
  _FakeRecommendations(this._state);

  final RecommendationsState _state;

  @override
  RecommendationsState build() => _state;
  @override
  Future<void> refreshStale() async {}
}

class _FakeReader extends RemotePlaylistReader {
  _FakeReader(this._state)
    : super(const RemotePlaylistRef(pluginId: 'one', playlistId: 'p0'));

  RemotePlaylistState _state;
  int reads = 0;
  int readsAll = 0;
  int refreshes = 0;

  void set(RemotePlaylistState next) => state = _state = next;

  @override
  RemotePlaylistState build() => _state;
  @override
  Future<void> readMore({bool byUser = false}) async => reads++;
  @override
  Future<void> readWhile(bool Function() wanted) async => readsAll++;
  @override
  Future<void> refresh() async => refreshes++;
}

class _FakePlay extends PlayRemotePlaylist {
  _FakePlay(super.ref, this.played);

  final List<String> played;

  /// 下一次的結果；null 是播了。
  static PlaylistPlayFailure? failure;

  @override
  Future<PlaylistPlayFailure?> call(
    RemotePlaylistRef playlist, {
    bool shuffle = false,
    void Function()? onStarted,
  }) async {
    played.add('${playlist.playlistId}${shuffle ? ' shuffled' : ''}');
    return failure;
  }
}

/// WCAG 的對比；[ink] 半透明時先疊在 [on] 上。
double _contrast(Color ink, Color on) {
  final a = Color.alphaBlend(ink, on).computeLuminance() + .05;
  final b = on.computeLuminance() + .05;
  return a > b ? a / b : b / a;
}

class _SilentPlayback extends Playback {
  @override
  PlaybackState? build() => null;
  void playing(Track track) =>
      state = PlaybackState(track: track, status: PlaybackStatus.playing);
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
