import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/played_list.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/cover_hero.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/chart_shelf.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:fmp/ui/home/shortcuts.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_mix.dart';

/// 整張榜、今日熱門與首頁捷徑（決定 0170）。榜由測試直接給，佇列是真的，播放是假的。
void main() {
  const phone = Size(390, 844);
  const desktop = Size(1280, 800);
  final now = DateTime(2026, 12, 31, 12);
  const ChartRef hot = (pluginId: 'demo', chartId: 'hot');
  const ChartRef fresh = (pluginId: 'demo', chartId: 'new');
  const ChartRef other = (pluginId: 'other', chartId: 'hot');

  late Directory dir;
  late Log log;
  late PluginHost host;
  late _Charts charts;
  late ProviderContainer container;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    dir = Directory.systemTemp.createTempSync('fmp_chart_page_');
    log = await Log.open(dir, minimumLevel: LogLevel.debug);
    PluginBundle plugin(String id, List<String> charts) => PluginBundle(
      code: '',
      manifest: jsonEncode({
        'id': id,
        'name': id,
        'version': '1.0.0',
        'capabilities': ['charts'],
        'charts': [
          for (final chart in charts)
            {
              'id': chart,
              'title': {'en': '$id $chart'},
              if (id == 'demo' && chart == 'hot') 'service': 'Demo Music',
              if (id == 'demo')
                'description': {'en': '$chart songs', 'zh-TW': '$chart 說明'},
            },
        ],
        'domains': ['api.example.com'],
      }),
    );
    host = PluginHost(
      bundles: [
        plugin('demo', ['hot', 'new']),
        plugin('other', ['hot']),
      ],
      log: log,
    );
  });
  tearDown(() async {
    LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale);
    await host.close();
    await log.close();
    dir.deleteSync(recursive: true);
  });

  Track track(ChartRef chart, int n, {TrackAccess? access}) => Track(
    ref: TrackRef(
      pluginId: chart.pluginId,
      trackId: '${chart.pluginId}-${chart.chartId}-$n',
    ),
    title: '${chart.pluginId} ${chart.chartId} #$n',
    author: 'Artist',
    duration: const Duration(minutes: 3),
    coverUrl: 'https://img.example.com/${chart.pluginId}-${chart.chartId}-$n',
    access: access,
  );

  List<Track> hundred(ChartRef chart, {Set<int> locked = const {}}) => [
    for (var n = 1; n <= 100; n++)
      track(
        chart,
        n,
        access: locked.contains(n) ? TrackAccess.membership : null,
      ),
  ];

  SourceChart source(
    ChartRef ref, {
    List<Track>? tracks,
    AppError? error,
    bool notHere = false,
  }) {
    final manifest = host.plugins
        .firstWhere((p) => p.manifest.id == ref.pluginId)
        .manifest;
    return SourceChart(
      manifest: manifest,
      declaration: manifest.charts.firstWhere((c) => c.id == ref.chartId),
      error: error,
      notHere: notHere,
      chart: tracks == null
          ? null
          : Chart(
              tracks: tracks,
              fetchedAt: now.subtract(const Duration(minutes: 5)),
            ),
    );
  }

  Future<void> start(
    WidgetTester tester,
    Size size, {
    List<SourceChart>? all,
    List<PlayedList> played = const [],
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    charts = _Charts(
      all ??
          [
            for (final ref in [hot, other, fresh])
              source(ref, tracks: hundred(ref)),
          ],
    );
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          pluginHostProvider.overrideWith((_) => host),
          ...withoutMix,
          chartsProvider.overrideWith(() => charts),
          chartsClockProvider.overrideWithValue(() => now),
          listPlaysClockProvider.overrideWithValue(() => now),
          if (played.isNotEmpty)
            listPlaysProvider.overrideWith(() => _Played(played)),
          playbackProvider.overrideWith(_SilentPlayback.new),
          coverImageLoaderProvider.overrideWithValue(
            (_) => MemoryImage(_transparentPng),
          ),
        ],
      ),
    );
    await _settle(tester);
    container = ProviderScope.containerOf(
      tester.element(find.byType(HomePage)),
    );
  }

  List<String> queued() => [
    for (final entry in container.read(queueProvider).entries)
      entry.track.title,
  ];
  List<(Object, int)> plays() => [
    for (final p in container.read(listPlaysProvider)!) (p.list, p.plays),
  ];
  Finder card(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(ChartCard));
  Finder onCard(String title) =>
      find.descendant(of: find.byType(ChartCard), matching: find.text(title));
  Finder onPage(Finder finder) =>
      find.descendant(of: find.byType(PlaylistView), matching: finder);
  Finder tile(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(ShortcutTile));
  List<String> tiles(WidgetTester tester) => [
    for (final tile in tester.widgetList<ShortcutTile>(
      find.byType(ShortcutTile),
    ))
      tile.title,
  ];
  Future<TestPointer> hover(WidgetTester tester, Finder at) async {
    final pointer = TestPointer(9, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(tester.getCenter(at)));
    await _settle(tester);
    return pointer;
  }

  group('a whole chart', () {
    testMac('the cover moves from the card to the header and back, and home '
        'stays where it was', (tester) async {
      await start(tester, const Size(1280, 600));
      final list = find.descendant(
        of: find.byType(HomePage),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axis == Axis.vertical,
        ),
      );
      final position = tester.state<ScrollableState>(list.first).position
        ..jumpTo(60);
      await tester.pump();
      final cover = find.descendant(
        of: card('demo hot'),
        matching: find.byType(CoverHero),
      );
      final from = tester.getRect(cover);

      await tester.tap(onCard('demo hot'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final flying = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is FittedBox && w.child is DecoratedBox,
        ),
      );
      expect(flying.width, inExclusiveRange(from.width, 176));
      await _settle(tester);
      expect(tester.getSize(onPage(find.byType(CoverHero)).first).width, 176);

      await tester.tap(find.byTooltip('返回'));
      await _settle(tester);
      expect(find.byType(PlaylistView), findsNothing);
      expect(position.pixels, 60);
      expect(tester.getRect(cover), from);
    });

    testMac('lists a hundred songs with their ranks, one a row, and has no '
        'find or sort', (tester) async {
      await start(tester, desktop);
      await tester.tap(onCard('demo hot'));
      await _settle(tester);
      expect(find.text('100 首'), findsOneWidget);
      expect(find.byTooltip('在歌單裡找'), findsNothing);
      expect(find.byTooltip('排序：歌單的順序'), findsNothing);
      final rows = onPage(find.byType(TrackRow));
      final first = tester.widget<TrackRow>(rows.first);
      expect((first.rank, first.track.title), (1, 'demo hot #1'));
      expect(
        tester.getTopLeft(rows.at(1)).dy - tester.getTopLeft(rows.first).dy,
        66,
      );
      await tester.scrollUntilVisible(
        find.text('demo hot #100'),
        900,
        scrollable: onPage(find.byType(Scrollable)).first,
      );
      expect(
        tester
            .widget<TrackRow>(
              find.ancestor(
                of: find.text('demo hot #100'),
                matching: find.byType(TrackRow),
              ),
            )
            .rank,
        100,
      );
    });

    testMac('a chip changes the chart in place: the songs fade in, back goes '
        'home', (tester) async {
      await start(tester, desktop);
      await tester.tap(onCard('demo hot'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(FilterChipButton, 'demo new'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final fade = tester.widget<SliverFadeTransition>(
        onPage(find.byType(SliverFadeTransition)),
      );
      expect(fade.opacity.value, inExclusiveRange(0, 1));
      await _settle(tester);
      expect(onPage(find.text('demo new #1')), findsOneWidget);
      expect(onPage(find.text('demo hot #1')), findsNothing);
      await tester.tap(find.byTooltip('返回'));
      await _settle(tester);
      expect(find.byType(PlaylistView), findsNothing);
    });

    testMac('what the chart is stands under its title, not on the card, and '
        'fades to the next one', (tester) async {
      await start(tester, desktop);
      expect(find.text('hot 說明'), findsNothing);
      await tester.tap(onCard('demo hot'));
      await _settle(tester);
      final title = tester.getRect(onPage(find.text('demo demo hot')).first);
      final said = tester.getRect(find.text('hot 說明'));
      final count = tester.getRect(find.text('100 首'));
      expect(said.left, title.left);
      expect(said.top, greaterThanOrEqualTo(title.bottom));
      expect(count.top, greaterThanOrEqualTo(said.bottom));

      await tester.tap(find.widgetWithText(FilterChipButton, 'demo new'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      // 途中兩句疊著，一淡出一淡入。
      expect(find.text('hot 說明'), findsOneWidget);
      expect(find.text('new 說明'), findsOneWidget);
      await _settle(tester);
      expect(find.text('hot 說明'), findsNothing);
      // 沒宣告說明的就沒有這一行。
      await tester.tap(find.widgetWithText(FilterChipButton, 'other hot'));
      await _settle(tester);
      expect(find.textContaining('說明'), findsNothing);
    });

    testMac('play all replaces the queue without the songs that cannot be '
        'heard, counts once, and then pauses', (tester) async {
      await start(
        tester,
        desktop,
        all: [
          source(hot, tracks: hundred(hot, locked: {1, 3})),
        ],
      );
      await tester.tap(onCard('demo hot'));
      await _settle(tester);
      expect(find.text('100 首，2 首要會員'), findsOneWidget);
      await tester.tap(find.text('播放全部'));
      await _settle(tester);
      expect(queued(), hasLength(98));
      expect(queued().take(2), ['demo hot #2', 'demo hot #4']);
      expect(plays(), [(hot, 1)]);
      await tester.tap(onPage(find.text('暫停')));
      await _settle(tester);
      expect(plays(), [(hot, 1)]);
      expect(_SilentPlayback.pauses, 1);
    });

    testMac('refresh fetches only this chart; how old it is shows on the '
        'button', (tester) async {
      await start(tester, desktop);
      await tester.tap(onCard('demo hot'));
      await _settle(tester);
      final refresh = find.byTooltip('重新整理，5 分鐘前更新');
      await tester.tap(refresh);
      expect(charts.refreshes, [hot]);

      await hover(tester, refresh);
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester);
      expect(find.text('重新整理，5 分鐘前更新'), findsOneWidget);
    });

    testMac('a chart that is not offered here is not on home; the source and '
        'its page say so, without a retry', (tester) async {
      await start(
        tester,
        desktop,
        all: [
          source(
            hot,
            error: const Unavailable(UnavailableReason.region),
            notHere: true,
          ),
          source(fresh, tracks: hundred(fresh)),
          source(other, tracks: hundred(other)),
        ],
        played: [
          PlayedList(list: hot, title: 'demo hot', plays: 9, lastPlayedAt: now),
        ],
      );
      final said = find.text('Demo Music 在這個地區不提供');
      expect(onCard('demo hot'), findsNothing);
      expect(onCard('demo new'), findsOneWidget);
      expect(tiles(tester).where((t) => t == 'demo demo hot'), isEmpty);
      // 看全部音源時不說。
      expect(said, findsNothing);

      await tester.tap(find.widgetWithText(FilterChipButton, 'demo'));
      await _settle(tester);
      expect(said, findsOneWidget);
      expect(find.text('重試'), findsNothing);
      expect(onCard('demo new'), findsOneWidget);

      await tester.tap(onCard('demo new'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(FilterChipButton, 'demo hot'));
      await _settle(tester);
      expect(onPage(said), findsOneWidget);
      expect(onPage(find.text('重試')), findsNothing);
      expect(onPage(find.text('播放全部')), findsNothing);
      // 換回有的那張，歌照常出來。
      await tester.tap(find.widgetWithText(FilterChipButton, 'demo new'));
      await _settle(tester);
      expect(onPage(find.text('demo new #1')), findsOneWidget);
    });

    testWidgets('on a phone the whole sentence is there', (tester) async {
      await start(
        tester,
        phone,
        all: [
          source(
            hot,
            error: const Unavailable(UnavailableReason.region),
            notHere: true,
          ),
          source(fresh, tracks: hundred(fresh)),
          source(other, tracks: hundred(other)),
        ],
      );
      await tester.tap(find.widgetWithText(FilterChipButton, 'demo').first);
      await _settle(tester);
      final said = tester.renderObject<RenderParagraph>(
        find.text('Demo Music 在這個地區不提供'),
      );
      expect(said.didExceedMaxLines, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testMac('offline it keeps the songs and says so once', (tester) async {
      await start(
        tester,
        desktop,
        all: [source(hot, tracks: hundred(hot), error: const NetworkError())],
      );
      await tester.tap(onCard('demo hot'));
      await _settle(tester);
      expect(onPage(find.text('沒有網路')), findsOneWidget);
      expect(onPage(find.text('demo hot #1')), findsOneWidget);
      await tester.tap(onPage(find.text('重試')));
      expect(charts.refreshes, [hot]);
    });

    testMac('a chart with nothing that can be heard cannot be played', (
      tester,
    ) async {
      await start(
        tester,
        desktop,
        all: [
          source(
            hot,
            tracks: hundred(hot, locked: {for (var i = 1; i <= 100; i++) i}),
          ),
        ],
      );
      await tester.tap(onCard('demo hot'));
      await _settle(tester);
      await tester.tap(find.text('播放全部'), warnIfMissed: false);
      await _settle(tester);
      expect(queued(), isEmpty);
    });

    for (final size in [phone, const Size(720, 560), const Size(2560, 1440)]) {
      testMac('nothing overflows at ${size.width}, with large text too', (
        tester,
      ) async {
        await start(tester, size);
        await tester.tap(onCard('demo hot'));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        tester.platformDispatcher.textScaleFactorTestValue = 1.9;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _settle(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('the cards', () {
    testMac('the play button is there only under the mouse, and plays the '
        'whole chart; the playing one shows the equalizer', (tester) async {
      await start(tester, desktop);
      final play = find.descendant(
        of: card('demo hot'),
        matching: find.byTooltip('播放'),
      );
      expect(opacityAbove(tester, play), 0);
      await hover(tester, onCard('demo hot'));
      expect(opacityAbove(tester, play), 1);
      await tester.tap(play);
      await _settle(tester);
      expect(queued(), hasLength(100));
      expect(find.byType(PlaylistView), findsNothing);

      await hover(tester, find.text('首頁').first);
      expect(
        find.descendant(
          of: card('demo hot'),
          matching: find.byWidgetPredicate((w) => w is Equalizer && w.playing),
        ),
        findsNWidgets(2), // 卡片的右上角與第一首
      );
    });

    testWidgets('a phone has no play button; the title opens the chart', (
      tester,
    ) async {
      await start(tester, phone);
      final play = find.descendant(
        of: card('demo hot'),
        matching: find.byTooltip('播放'),
      );
      expect(opacityAbove(tester, play), 0);
      expect(
        tester.getSize(
          find.descendant(
            of: card('demo hot'),
            matching: find.bySemanticsLabel('demo hot'),
          ),
        ),
        isNotNull,
      );
      await tester.tap(onCard('demo hot'));
      await _settle(tester);
      expect(find.byType(PlaylistView), findsOneWidget);
    });

    testMac('the section title opens the first chart', (tester) async {
      await start(tester, desktop);
      await tester.tap(find.text('排行榜'));
      await _settle(tester);
      expect(onPage(find.text('demo hot #1')), findsOneWidget);
    });
  });

  for (final (width, height, wraps) in const [
    (720.0, 900.0, true),
    (390.0, 844.0, false),
  ]) {
    testMac('$width wide, the names of the charts '
        '${wraps ? 'go on a new line' : 'stay on one line'}', (tester) async {
      // 三張榜的名字不長，字大一點才放不下。
      tester.platformDispatcher.textScaleFactorTestValue = 1.9;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await start(
        tester,
        Size(width, height),
        all: [
          for (final ref in [hot, other, fresh]) source(ref, tracks: const []),
        ],
      );
      openChart(tester.element(find.byType(HomePage)), hot);
      await _settle(tester);
      final chips = onPage(find.byType(FilterChipButton));
      expect(chips, findsNWidgets(3));
      expect({
        for (var i = 0; i < 3; i++) tester.getTopLeft(chips.at(i)).dy,
      }, hasLength(wraps ? greaterThan(1) : 1));
    });
  }

  group('shortcuts', () {
    PlayedList played(Object list, int plays, {String title = 'Mine'}) =>
        PlayedList(list: list, title: title, plays: plays, lastPlayedAt: now);

    testMac('today’s hits comes first and plays every source in turn, '
        'skipping what cannot be heard', (tester) async {
      await start(
        tester,
        desktop,
        all: [
          source(hot, tracks: hundred(hot, locked: {1})),
          source(other, tracks: hundred(other)),
        ],
      );
      expect(tiles(tester), ['今日熱門', 'demo demo hot', 'other other hot']);
      await tester.tap(tile('今日熱門'));
      await _settle(tester);
      final rows = tester.widgetList<TrackRow>(onPage(find.byType(TrackRow)));
      expect(rows.take(3).map((r) => (r.rank, r.track.title)), [
        (1, 'demo hot #2'),
        (2, 'other hot #1'),
        (3, 'demo hot #3'),
      ]);
      await tester.tap(find.text('播放全部'));
      await _settle(tester);
      expect(queued(), hasLength(100));
      expect(queued().take(2), ['demo hot #2', 'other hot #1']);
      // 它一直在第一格，不用記。
      expect(plays(), isEmpty);
      await tester.tap(find.byTooltip('返回'));
      await _settle(tester);
      expect(
        find.descendant(
          of: tile('今日熱門'),
          matching: find.byWidgetPredicate((w) => w is Equalizer && w.playing),
        ),
        findsOneWidget,
      );
    });

    testMac('what is played most comes next; playing one does not move the '
        'tiles until home opens again', (tester) async {
      const playlist = RemotePlaylistRef(pluginId: 'demo', playlistId: 'p');
      await start(
        tester,
        desktop,
        played: [played(playlist, 9), played(fresh, 4), played(other, 4)],
      );
      const before = [
        '今日熱門',
        'Mine',
        'demo demo new',
        'other other hot',
        'demo demo hot',
      ];
      expect(tiles(tester), before);
      for (var i = 0; i < 5; i++) {
        container.read(listPlaysProvider.notifier).record(other, title: 'x');
      }
      await _settle(tester);
      expect(tiles(tester), before);
      await tester.tap(find.text('音樂庫').first);
      await _settle(tester);
      await tester.tap(find.text('首頁').first);
      await _settle(tester);
      expect(tiles(tester), [
        '今日熱門',
        'Mine',
        'other other hot',
        'demo demo new',
        'demo demo hot',
      ]);
    });

    testMac('from a tile the cover comes from the tile, not from the card of '
        'the same chart', (tester) async {
      await start(tester, desktop);
      final cover = find.descendant(
        of: tile('demo demo hot'),
        matching: find.byType(CoverHero),
      );
      final from = tester.getRect(cover);
      await tester.tap(tile('demo demo hot'));
      await tester.pump();
      await tester.pump();
      final flying = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is FittedBox && w.child is DecoratedBox,
        ),
      );
      expect(flying.top, moreOrLessEquals(from.top, epsilon: 4));
      await _settle(tester);
      expect(onPage(find.text('demo hot #1')), findsOneWidget);
    });

    testMac('while the charts load the places are kept', (tester) async {
      await start(tester, desktop, all: const []);
      expect(find.byType(ShortcutGrid), findsNothing);
      charts.show(const ChartsState(starting: true));
      await _settle(tester);
      expect(find.byType(ShortcutGrid), findsOneWidget);
      expect(find.byType(ShortcutTile), findsNothing);
      final height = tester.getSize(find.byType(ShortcutGrid)).height;
      charts.show(
        ChartsState(
          charts: [
            for (final ref in [hot, other, fresh])
              source(ref, tracks: hundred(ref)),
          ],
        ),
      );
      await _settle(tester);
      expect(tester.getSize(find.byType(ShortcutGrid)).height, height);
    });

    test('six at most, no list twice, nothing from a source that is not '
        'shown or not there', () {
      const mine = RemotePlaylistRef(pluginId: 'demo', playlistId: 'a');
      List<Object> ids({String? only}) => [
        for (final s in shortcutsOf(
          mine: const [],
          source: only,
          charts: ChartsState(
            charts: [
              for (final ref in [hot, other, fresh])
                source(ref, tracks: hundred(ref)),
            ],
          ).only(only),
          recommended: [
            for (final (plugin, id) in [
              ('demo', 'a'),
              ('demo', 'b'),
              ('demo', 'c'),
            ])
              RemotePlaylist(
                ref: RemotePlaylistRef(pluginId: plugin, playlistId: id),
                title: id,
              ),
          ].where((p) => only == null || p.ref.pluginId == only).toList(),
          played: [
            played(
              const RemotePlaylistRef(pluginId: 'gone', playlistId: 'x'),
              9,
            ),
            played((pluginId: 'gone', chartId: 'x'), 8),
            played(other, 7),
            played(mine, 6),
          ],
          installed: (id) => id != 'gone',
        ))
          s.id,
      ];
      const b = RemotePlaylistRef(pluginId: 'demo', playlistId: 'b');
      expect(ids(), [const TodayHot(null), other, mine, hot, b, fresh]);
      expect(ids(only: 'other'), [const TodayHot('other'), other]);
    });
  });

  testMac('with only the keyboard, home goes from top to bottom; a row of '
      'cards is one stop', (tester) async {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    await start(tester, desktop);
    double at() {
      final box =
          FocusManager.instance.primaryFocus!.context!.findRenderObject()!
              as RenderBox;
      return box.localToGlobal(Offset.zero).dy;
    }

    bool within(Type type) =>
        FocusManager.instance.primaryFocus!.context!
                .findAncestorWidgetOfExactType<ShortcutGrid>() !=
            null &&
        type == ShortcutGrid;
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await _settle(tester);
    }

    Object? onCardOf() => FocusManager.instance.primaryFocus!.context!
        .findAncestorWidgetOfExactType<ChartCard>()
        ?.source
        ?.ref;

    // 走到捷徑；六格是一個停點，加上那一格的播放鈕。
    for (var i = 0; i < 12 && !within(ShortcutGrid); i++) {
      await press(LogicalKeyboardKey.tab);
    }
    expect(within(ShortcutGrid), isTrue);
    await press(LogicalKeyboardKey.tab);
    expect(within(ShortcutGrid), isTrue);
    await press(LogicalKeyboardKey.tab);
    expect(within(ShortcutGrid), isFalse);
    var last = at();
    final stops = <Object?>[];
    for (var i = 0; i < 20 && onCardOf() == null; i++) {
      await press(LogicalKeyboardKey.tab);
      expect(at(), greaterThanOrEqualTo(last - 30));
      last = at();
    }
    expect(onCardOf(), hot);
    await press(LogicalKeyboardKey.arrowRight);
    expect(onCardOf(), other);
    await press(LogicalKeyboardKey.end);
    expect(onCardOf(), fresh);
    await press(LogicalKeyboardKey.home);
    expect(onCardOf(), hot);
    // 再按 Tab 是這張卡的播放鈕，然後是卡上的歌，不是下一張卡。
    await press(LogicalKeyboardKey.tab);
    expect(onCardOf(), hot);
    await press(LogicalKeyboardKey.enter);
    expect(queued(), hasLength(100));
    await press(LogicalKeyboardKey.tab);
    stops.add(onCardOf());
    expect(stops, [null]);
    expect(
      tester
          .widgetList<TrackRow>(
            find.descendant(
              of: find.byType(ChartCard),
              matching: find.byType(TrackRow),
            ),
          )
          .where((r) => r.focused)
          .single
          .track
          .title,
      'demo hot #1',
    );
  });
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

class _Charts extends Charts {
  _Charts(this._initial);

  final List<SourceChart> _initial;
  final refreshes = <ChartRef?>[];

  @override
  ChartsState build() => ChartsState(charts: _initial);

  void show(ChartsState next) => state = next;

  @override
  Future<void> refreshStale() async {}

  @override
  Future<void> refresh({ChartRef? only, Set<String>? sources}) async =>
      refreshes.add(only);
}

class _Played extends ListPlays {
  _Played(this._initial);

  final List<PlayedList> _initial;

  @override
  List<PlayedList>? build() => _initial;
}

class _SilentPlayback extends Playback {
  static int pauses = 0;

  @override
  PlaybackState? build() {
    pauses = 0;
    return null;
  }

  @override
  Future<void> playFromStart(Track track, {Object? item}) async =>
      state = PlaybackState(track: track, status: PlaybackStatus.playing);

  @override
  Future<void> playPause() async => pauses++;

  @override
  void preloadNext(Track? track) {}
}

/// 桌面密度（macOS）的測試；跑完由框架還原平台。
void testMac(String description, WidgetTesterCallback body) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.macOS),
);

/// [finder] 外面所有淡入淡出相乘的透明度。
double opacityAbove(WidgetTester tester, Finder finder) => tester
    .widgetList<FadeTransition>(
      find.ancestor(of: finder, matching: find.byType(FadeTransition)),
    )
    .fold(1.0, (value, fade) => value * fade.opacity.value);
final _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGBgAAAABQABpfZFQAAAAABJRU5ErkJggg==',
);
