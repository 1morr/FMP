import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/home_source.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/selection_action_bar.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/chart_shelf.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/home/home_source.dart';
import 'package:fmp/ui/home/recent_section.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:material_ui/material_ui.dart';

import '../support/a11y.dart';
import '../support/fake_mix.dart';
import '../support/focus.dart';
import '../support/motion.dart' as motion;
import '../support/reselect.dart';
import '../support/shell.dart';

/// 首頁（`docs/design/home.html`）：近期熱門的各種狀態、繼續聽、四種版面與
/// 無障礙。排行榜的狀態由測試直接給（抓榜與快取在 `test/charts/`），插件只
/// 用來給 manifest，不會被呼叫。
void main() {
  const phone = Size(390, 844);
  const desktop = Size(1280, 800);
  final now = DateTime(2026, 11, 20, 12);

  late Directory logDir;
  late Log log;
  late PluginHost host;
  late _FakeCharts charts;
  late _FakeQueue queue;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    logDir = Directory.systemTemp.createTempSync('fmp_home_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    String manifest(String id, String name, {List<String> more = const []}) =>
        jsonEncode({
          'id': id,
          'name': name,
          'version': '1.0.0',
          'capabilities': ['charts', 'listParts'],
          'charts': [
            {
              'id': 'top',
              'title': {'en': '$name chart', 'zh-TW': '$name 排行榜'},
            },
            for (final chart in more)
              {
                'id': chart,
                'title': {'en': '$name $chart'},
              },
          ],
          'domains': ['api.example.com'],
        });
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: manifest('demo', 'Demo', more: ['two', 'three', 'four']),
          code: '',
        ),
        PluginBundle(manifest: manifest('other', 'Other'), code: ''),
        PluginBundle(manifest: manifest('third', 'Third'), code: ''),
      ],
      log: log,
    );
  });
  tearDown(() async {
    LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale);
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  PluginManifest manifestOf(String id) =>
      host.plugins.firstWhere((p) => p.manifest.id == id).manifest;

  Track track(String id, {String plugin = 'demo', int? parts}) => Track(
    ref: TrackRef(pluginId: plugin, trackId: id),
    title: 'Song $id',
    author: 'Artist $id',
    duration: const Duration(minutes: 3, seconds: 52),
    partCount: parts,
  );

  List<Track> ten([String plugin = 'demo']) => [
    for (var i = 1; i <= 10; i++) track('$plugin$i', plugin: plugin),
  ];

  SourceChart ready(
    String id, {
    int chart = 0,
    List<Track>? tracks,
    Duration age = const Duration(minutes: 5),
    AppError? error,
  }) => SourceChart(
    manifest: manifestOf(id),
    declaration: manifestOf(id).charts[chart],
    chart: Chart(tracks: tracks ?? ten(id), fetchedAt: now.subtract(age)),
    error: error,
  );

  SourceChart missing(String id, {AppError? error}) => SourceChart(
    manifest: manifestOf(id),
    declaration: manifestOf(id).charts.first,
    loading: error == null,
    error: error,
  );

  /// 只看 [plugin] 的榜時抓的是哪一張。
  ChartRef top(String plugin) => (pluginId: plugin, chartId: 'top');

  Future<void> start(
    WidgetTester tester,
    Size size, {
    List<SourceChart>? sources,
    bool starting = false,
    Queue initialQueue = Queue.empty,
    TemporaryPlay? temporary,
    PlaybackState? playback,
    bool reduceMotion = false,
    List<Track> recent = const [],
    Map<String, String> settings = const {},
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (reduceMotion) {
      motion.reduceMotion(tester);
    }
    charts = _FakeCharts(
      starting
          ? const ChartsState(starting: true)
          : ChartsState(charts: sources ?? [ready('demo')]),
    );
    queue = _FakeQueue(initialQueue);
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          pluginHostProvider.overrideWith((_) => host),
          ...withoutMix,
          chartsProvider.overrideWith(() => charts),
          chartsClockProvider.overrideWithValue(() => now),
          savedPlayHistoryProvider.overrideWithValue(recent),
          savedSettingsProvider.overrideWithValue(settings),
          queueProvider.overrideWith(() => queue),
          if (playback != null)
            playbackProvider.overrideWith(() => _FixedPlayback(playback)),
          temporaryPlayProvider.overrideWith(() => _FixedTemporary(temporary)),
        ],
      ),
    );
    await _settle(tester);
  }

  /// 只有最近播放、九首（桌面三欄三列），用來測清單的滑鼠與鍵盤。
  Future<void> startList(
    WidgetTester tester,
    Size size, {
    Queue initialQueue = Queue.empty,
    PlaybackState? playback,
  }) => start(
    tester,
    size,
    sources: const [],
    recent: ten(),
    initialQueue: initialQueue,
    playback: playback,
  );

  Finder rowTitled(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byWidgetPredicate((w) => w is TrackRow),
  );

  /// 榜卡上的字；捷徑上也有同一張榜的名稱。
  Finder onCard(String text) =>
      find.descendant(of: find.byType(ChartCard), matching: find.text(text));

  /// 骨架的一列。
  Finder skeleton(int rank) => find.byKey(ValueKey(('chart skeleton', rank)));

  group('phone', () {
    testWidgets('a chart is one card with its first three songs', (
      tester,
    ) async {
      await start(tester, phone);
      expect(find.text('排行榜'), findsOneWidget);
      expect(onCard('Demo 排行榜'), findsOneWidget);
      expect(find.text('Song demo3'), findsOneWidget);
      expect(find.text('Song demo4'), findsNothing);
      expect(tester.getSize(find.byType(ChartCard)), const Size(306, 252));
      // 多久前更新只在滑鼠移上去時出現，手機沒有。
      expect(opacityAbove(tester, find.text('5 分鐘前更新')), 0);
      expect(find.text('3:52'), findsNothing);
    });

    testWidgets('asks for stale charts every time it shows', (tester) async {
      await start(tester, phone);
      expect(charts.staleChecks, 1);
    });

    testWidgets('tapping a track plays it temporarily; its ⋮ opens the menu', (
      tester,
    ) async {
      await start(tester, phone);

      await tester.tap(find.text('Song demo2'));
      await tester.pump();
      expect(queue.calls, ['temporary demo2']);

      await tester.tap(find.byTooltip('更多').first);
      await _settle(tester);
      expect(find.text('加入佇列'), findsOneWidget);
    });

    testWidgets('the cards go right, the next one peeks in', (tester) async {
      await start(tester, phone, sources: [ready('demo'), ready('other')]);
      final first = tester.getRect(find.byType(ChartCard).first);
      final second = tester.getRect(find.byType(ChartCard).last);
      expect(first.left, 20);
      expect(second.top, first.top);
      expect(second.left, first.right + 12);
      expect(second.left, lessThan(phone.width));
    });

    testWidgets('while loading the ranks show with skeleton rows', (
      tester,
    ) async {
      await start(tester, phone, sources: [missing('demo')]);
      expect(onCard('Demo 排行榜'), findsOneWidget);
      expect(skeleton(3), findsOneWidget);
      expect(skeleton(4), findsNothing);
    });

    testWidgets('while the plugins are still loading there are skeleton '
        'cards', (tester) async {
      await start(tester, phone, starting: true);
      expect(find.byType(ChartCard), findsNWidgets(3));
    });

    testWidgets('a chart that failed without a saved one shows why and '
        'retries only itself', (tester) async {
      await start(
        tester,
        phone,
        sources: [
          missing('other', error: const RateLimited()),
          ready('demo'),
        ],
      );
      expect(find.text('請求太頻繁，被 Other 限流。'), findsOneWidget);
      expect(find.text('沒有網路'), findsNothing);
      expect(find.text('Song demo1'), findsOneWidget);
      await tester.tap(find.text('重試'));
      expect(charts.refreshes, [top('other')]);
    });

    testWidgets('offline is said once beside the title; saved charts stay, '
        'and a chart never loaded has no card', (tester) async {
      const offline = NetworkError();
      await start(
        tester,
        phone,
        sources: [
          ready('demo', error: offline, age: const Duration(hours: 3)),
          missing('other', error: offline),
        ],
      );
      expect(find.text('沒有網路'), findsOneWidget);
      expect(find.text('Song demo1'), findsOneWidget);
      expect(find.byType(ChartCard), findsOneWidget);
      expect(opacityAbove(tester, find.text('3 小時前更新')), 0);

      await tester.tap(find.text('重試'));
      expect(charts.refreshes, [null]);
      charts.show(ChartsState(charts: [ready('demo'), ready('other')]));
      await _settle(tester);
      expect(find.text('沒有網路'), findsNothing);
      expect(find.byType(ChartCard), findsNWidgets(2));
    });

    for (final (locale, text, retry) in [
      (AppLocale.zhTw, '連不上 Other', '重試'),
      (AppLocale.zhCn, '连不上 Other', '重试'),
      (AppLocale.en, "Can't reach Other", 'Retry'),
    ]) {
      testWidgets('one source that cannot be reached is named, and only it is '
          'fetched again: $text', (tester) async {
        await start(
          tester,
          phone,
          sources: [
            // 還在抓的。
            missing('demo'),
            missing('other', error: const NetworkError()),
          ],
        );
        LocaleSettings.setLocaleSync(locale);
        await _settle(tester);
        expect(find.text(text), findsOneWidget);
        expect(find.text('沒有網路'), findsNothing);
        expect(find.byType(ChartCard), findsOneWidget);
        await tester.tap(find.text(retry));
        expect(charts.refreshes, [
          {'other'},
        ]);
      });
    }

    testWidgets('a long line about sources is cut, not the page', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        sources: [
          ready('demo'),
          missing('other', error: const NetworkError()),
        ],
      );
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('重試').hitTestable(), findsOneWidget);
    });

    testWidgets('two sources that cannot be reached are both named on a '
        'phone', (tester) async {
      await start(
        tester,
        phone,
        sources: [
          ready('demo'),
          missing('other', error: const NetworkError()),
          missing('third', error: const NetworkError()),
        ],
      );
      final line = tester.renderObject<RenderParagraph>(
        find.text('連不上 Other、Third'),
      );
      expect(line.didExceedMaxLines, isFalse);
      expect(tester.takeException(), isNull);
    });

    for (final scale in [1.9, 2.1]) {
      testWidgets('the songs on a card fit with text at $scale', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await start(tester, phone);
        final row = find.byType(TrackRow).first;
        final texts = find.descendant(of: row, matching: find.byType(Text));
        for (final text in texts.evaluate()) {
          final rect = tester.getRect(find.byWidget(text.widget));
          expect(rect.top, greaterThanOrEqualTo(tester.getRect(row).top));
          expect(rect.bottom, lessThanOrEqualTo(tester.getRect(row).bottom));
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a chart that could not update for another reason says how '
        'old it is', (tester) async {
      await start(
        tester,
        phone,
        sources: [
          ready(
            'demo',
            error: const RateLimited(),
            age: const Duration(minutes: 90),
          ),
        ],
      );
      expect(opacityAbove(tester, find.text('1 小時前更新')), 1);
    });

    testWidgets('never loaded and offline leaves only the title and retry', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        sources: [
          for (final id in ['demo', 'other'])
            missing(id, error: const NetworkError()),
        ],
      );
      expect(find.text('沒有網路'), findsOneWidget);
      expect(find.byType(ChartCard), findsNothing);
      await tester.tap(find.text('重試'));
      expect(charts.refreshes, [null]);
    });

    testWidgets('without a source that declares charts there is no section', (
      tester,
    ) async {
      await start(tester, phone, sources: const []);
      expect(find.textContaining('排行榜'), findsNothing);
    });

    testWidgets('pulling down refreshes every chart', (tester) async {
      await start(tester, phone);

      final drag = await tester.startGesture(
        tester.getCenter(find.text('Song demo1')),
      );
      for (var i = 0; i < 20; i++) {
        await drag.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      expect(charts.refreshes, [null]);
    });

    testWidgets('a multi-part video shows its part count', (tester) async {
      await start(
        tester,
        phone,
        sources: [
          ready('demo', tracks: [track('multi', parts: 3), ...ten().skip(1)]),
        ],
      );
      expect(find.text('3P'), findsOneWidget);
    });

    testWidgets('⋮, the sources and retry take 44 tall taps', (tester) async {
      final semantics = tester.ensureSemantics();
      await start(
        tester,
        phone,
        sources: [
          missing('other', error: const NotFound()),
          ready('demo'),
        ],
      );
      await expectAccessible(tester, touch: true);
      semantics.dispose();
    });
  });

  group('chart cards', () {
    List<SourceChart> five() => [
      for (var i = 0; i < 4; i++)
        ready(
          'demo',
          chart: i,
          tracks: [for (var n = 1; n <= 9; n++) track('c$i-$n')],
        ),
      ready('other'),
    ];

    // 數字是定案樣稿的：高 228、露出 28。
    for (final (size, whole) in const [
      (Size(1440, 900), 3),
      (Size(1000, 800), 2),
      (Size(720, 560), 1),
    ]) {
      testMac('$size: $whole whole cards, and part of the next shows', (
        tester,
      ) async {
        await start(tester, size, sources: five());
        final cards = find.byType(ChartCard);
        expect(tester.getSize(cards.first).height, 228);
        final viewport = tester.getRect(
          find
              .ancestor(of: cards.first, matching: find.byType(Scrollable))
              .first,
        );
        final peeking = [
          for (final card in cards.evaluate())
            tester.getRect(find.byWidget(card.widget)),
        ].where((r) => r.left < viewport.right && r.right > viewport.right);
        expect(viewport.right - peeking.single.left, closeTo(28, .01));
        expect([
          for (final card in cards.evaluate())
            if (tester.getRect(find.byWidget(card.widget)).right <=
                viewport.right)
              card,
        ], hasLength(whole));
      });
    }

    testMac('the title, the section title and the cards share a left edge', (
      tester,
    ) async {
      await start(tester, desktop, sources: five(), recent: ten());
      final left = tester
          .getTopLeft(
            find
                .descendant(
                  of: find.byType(HomePage),
                  matching: find.text('首頁'),
                )
                .first,
          )
          .dx;
      expect(tester.getTopLeft(find.text('排行榜')).dx, left);
      expect(tester.getTopLeft(find.byType(ChartCard).first).dx, left);
      expect(tester.getTopLeft(find.text('最近播放')).dx, left);
    });

    testMac('the age shows while the mouse is over the card', (tester) async {
      await start(tester, desktop);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      final age = find.text('5 分鐘前更新');
      expect(opacityAbove(tester, age), 0);
      await mouse.moveTo(tester.getCenter(onCard('Demo 排行榜')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(opacityAbove(tester, age), inExclusiveRange(0, 1));
      await _settle(tester);
      expect(opacityAbove(tester, age), 1);
      await mouse.removePointer();
    });

    testMac('the hidden age takes no room from a long name', (tester) async {
      await start(tester, desktop, sources: five());
      LocaleSettings.setLocaleSync(AppLocale.en);
      await _settle(tester);
      final age = find.ancestor(
        of: find.text('5 min ago').first,
        matching: find.byType(AnimatedAlign),
      );
      expect(tester.getSize(age).width, 0);
    });

    testMac('the arrows and a drag both move the row', (tester) async {
      await start(tester, desktop, sources: five());
      double left() => tester.getTopLeft(find.byType(ChartCard).first).dx;
      final before = left();
      await tester.tap(find.byTooltip('往後翻'));
      await _settle(tester);
      final turned = left();
      expect(turned, lessThan(before));
      await tester.drag(
        onCard('Demo four'),
        const Offset(200, 0),
        kind: PointerDeviceKind.mouse,
      );
      await _settle(tester);
      expect(left(), greaterThan(turned));
      expect(queue.calls, isEmpty);
    });
  });

  group('sources', () {
    final heard = [track('r1'), track('r2', plugin: 'other')];
    Finder chip(String name) => find.widgetWithText(FilterChipButton, name);
    Finder recent(String id) => rowTitled('Song $id');

    testMac('choosing one shows only what it has, cross-fades, and is '
        'saved', (tester) async {
      await start(
        tester,
        desktop,
        sources: [ready('demo'), ready('other')],
        recent: heard,
      );
      expect(recent('r1'), findsOneWidget);
      await tester.tap(chip('Other'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(opacityAbove(tester, onCard('Demo 排行榜')), inExclusiveRange(0, 1));
      await _settle(tester);
      expect(onCard('Demo 排行榜'), findsNothing);
      expect(onCard('Other 排行榜'), findsOneWidget);
      expect(recent('r1'), findsNothing);
      expect(recent('r2'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomePage)),
      );
      expect(container.read(homeSourceProvider), 'other');
    });

    testMac('is still chosen after a restart; a source that is gone counts '
        'as all', (tester) async {
      final both = [ready('demo'), ready('other')];
      await start(
        tester,
        desktop,
        sources: both,
        settings: {'home.source': 'other'},
      );
      expect(find.byType(ChartCard), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await start(
        tester,
        desktop,
        sources: both,
        settings: {'home.source': 'gone'},
      );
      expect(find.byType(ChartCard), findsNWidgets(2));
    });

    testMac('a source without anything heard has no recent section', (
      tester,
    ) async {
      await start(
        tester,
        desktop,
        sources: [ready('demo'), ready('other')],
        recent: [track('r1')],
        settings: {'home.source': 'other'},
      );
      expect(find.text('最近播放'), findsNothing);
    });

    testMac('one source has nothing to switch', (tester) async {
      await start(tester, desktop);
      expect(find.byType(FilterChipButton), findsNothing);
    });

    testMac('more than four sources are one button with a menu', (
      tester,
    ) async {
      String? chosen;
      tester.view
        ..physicalSize = desktop
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sources = [
        for (var i = 0; i < 5; i++)
          PluginManifest.parse(
            jsonEncode({
              'id': 's$i',
              'name': 'Source $i',
              'version': '1.0.0',
              'capabilities': <String>[],
              'domains': ['example.com'],
            }),
          ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          child: TranslationProvider(
            child: MaterialApp(
              theme: buildTheme(
                brightness: Brightness.dark,
                density: Density.pointer,
              ),
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => HomeSourceFilter(
                    sources: sources,
                    selected: chosen = ref.watch(homeSourceProvider),
                    width: 800,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('全部音源'));
      await _settle(tester);
      await tester.tap(find.text('Source 3'));
      await _settle(tester);
      expect(chosen, 's3');
      expect(find.text('全部音源'), findsNothing);
      expect(chip('Source 3'), findsOneWidget);
    });
  });

  group('mouse', () {
    testMac('one click plays; ⌘ or ⇧ click only selects', (tester) async {
      await startList(tester, desktop);

      await tester.tap(find.text('Song demo2'));
      await tester.pump();
      expect(queue.calls, ['temporary demo2']);

      Future<void> clickWith(LogicalKeyboardKey key, String title) async {
        await tester.sendKeyDownEvent(key);
        await tester.tap(find.text(title), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(key);
        await tester.pump();
      }

      await clickWith(LogicalKeyboardKey.metaLeft, 'Song demo3');
      await clickWith(LogicalKeyboardKey.shiftLeft, 'Song demo5');
      expect(queue.calls, hasLength(1));
      expect(
        [
          for (final row in tester.widgetList<TrackRow>(find.byType(TrackRow)))
            if (row.selected) row.track.title,
        ],
        ['Song demo3', 'Song demo4', 'Song demo5'],
      );
    });

    testMac('clicking the track that is playing pauses it', (tester) async {
      await startList(
        tester,
        desktop,
        playback: PlaybackState(
          track: track('demo2'),
          status: PlaybackStatus.playing,
        ),
      );
      await tester.tap(rowTitled('Song demo2'));
      await tester.pump();
      expect(queue.calls, isEmpty);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomePage)),
      );
      final fixed = container.read(playbackProvider.notifier) as _FixedPlayback;
      expect(fixed.playPauses, 1);
    });

    testMac('a right click opens the menu of the track', (tester) async {
      await startList(tester, desktop);
      await tester.tap(find.text('Song demo2'), buttons: kSecondaryButton);
      await _settle(tester);
      expect(find.text('加入佇列'), findsOneWidget);
      expect(queue.calls, isEmpty);
    });
  });

  testMac('the row that is loading shows a ring', (tester) async {
    await startList(
      tester,
      desktop,
      playback: PlaybackState(
        track: track('demo2'),
        status: PlaybackStatus.loading,
      ),
    );
    expect(
      find.descendant(
        of: rowTitled('Song demo2'),
        matching: find.byType(LoadingRing),
      ),
      findsOneWidget,
    );
  });

  group('keyboard', () {
    Future<void> tab(WidgetTester tester, {bool back = false}) async {
      if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    bool onCharts() =>
        FocusManager.instance.primaryFocus?.debugLabel == 'home recent';

    /// 按 Tab 走到榜上；走不到就失敗，不會一直按。
    Future<void> tabToCharts(WidgetTester tester) async {
      for (var i = 0; i < 30 && !onCharts(); i++) {
        await tab(tester);
      }
      expect(onCharts(), isTrue, reason: 'Tab never reached the charts');
    }

    testMac('Tab selects the first row with a ring, the arrow keys follow the '
        'grid and ↩ plays', (tester) async {
      await startList(tester, desktop);
      await tabToCharts(tester);
      expectRingInSight(tester, rowTitled('Song demo1'));

      Future<void> press(LogicalKeyboardKey key, String title) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expectRingInSight(tester, rowTitled(title));
      }

      await press(LogicalKeyboardKey.arrowDown, 'Song demo4');
      await press(LogicalKeyboardKey.arrowRight, 'Song demo5');
      await press(LogicalKeyboardKey.arrowDown, 'Song demo8');
      await press(LogicalKeyboardKey.arrowDown, 'Song demo8');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await press(LogicalKeyboardKey.arrowLeft, 'Song demo7');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(queue.calls, ['temporary demo8', 'temporary demo7']);
    });

    testMac('on the charts ↓ walks down a card, → goes to the next card and '
        'brings it into view; Tab goes on to the recent ones', (tester) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      await start(
        tester,
        desktop,
        sources: [
          for (var i = 0; i < 4; i++)
            ready(
              'demo',
              chart: i,
              tracks: [for (var n = 1; n <= 9; n++) track('c$i-$n')],
            ),
        ],
        recent: [track('r1')],
      );
      String? focused() => tester
          .widgetList<TrackRow>(find.byType(TrackRow))
          .where((row) => row.focused)
          .firstOrNull
          ?.track
          .ref
          .trackId;
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await _settle(tester);
      }

      final seen = <String>[];
      for (var i = 0; i < 30 && !seen.contains('r1'); i++) {
        await press(LogicalKeyboardKey.tab);
        if (focused() case final id? when id != seen.lastOrNull) seen.add(id);
      }
      // 由上到下：先榜，再最近播放。
      expect(seen, ['c0-1', 'r1']);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      while (focused() != 'c0-1') {
        await press(LogicalKeyboardKey.tab);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await press(LogicalKeyboardKey.arrowDown);
      expect(focused(), 'c0-2');
      for (var i = 0; i < 3; i++) {
        await press(LogicalKeyboardKey.arrowRight);
      }
      expect(focused(), 'c3-2');
      expectRingInSight(tester, rowTitled('Song c3-2'));
    });

    for (final size in const [Size(720, 560), desktop]) {
      testMac('${size.width.toInt()} x ${size.height.toInt()}: Tab leaves the '
          'charts, comes back round, and every stop shows one ring', (
        tester,
      ) async {
        await startList(tester, size);
        await tabToCharts(tester);
        final ring = find.byWidgetPredicate((w) => w is FocusRing && w.visible);
        var back = false;
        for (var i = 0; i < 30 && !back; i++) {
          await tab(tester);
          final context = FocusManager.instance.primaryFocus!.context!;
          final field =
              context.widget is EditableText ||
              context.findAncestorWidgetOfExactType<EditableText>() != null;
          expect(ring, field ? findsNothing : findsOneWidget);
          back = onCharts();
        }
        expect(back, isTrue);
      });
    }

    testMac('a focused text button is pressed with Enter; Space still plays '
        'and pauses', (tester) async {
      await start(
        tester,
        desktop,
        sources: [missing('demo', error: const NotFound())],
        playback: PlaybackState(
          track: track('q'),
          status: PlaybackStatus.paused,
        ),
      );
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      Focus.of(
        tester.element(
          find
              .ancestor(of: find.text('重試'), matching: find.byType(FocusRing))
              .first,
        ),
      ).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(charts.refreshes, isEmpty);
      final fixed = ProviderScope.containerOf(
        tester.element(find.byType(HomePage)),
      ).read(playbackProvider.notifier) as _FixedPlayback;
      expect(fixed.playPauses, 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(charts.refreshes, [top('demo')]);
    });

    testMac('Tab leaves the charts, walks everything with one ring at every '
        'step, and reaches the queue', (tester) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      await startList(
        tester,
        desktop,
        initialQueue: Queue.empty.add(ten().take(4).toList()).jumpTo(0),
        playback: PlaybackState(
          track: ten().first,
          status: PlaybackStatus.paused,
          duration: const Duration(minutes: 3),
        ),
      );
      final ring = find.byWidgetPredicate((w) => w is FocusRing && w.visible);
      final inQueue = find.ancestor(of: ring, matching: find.byType(UpNext));
      final rows = find.ancestor(of: ring, matching: find.byType(TrackRow));
      var reached = false;
      for (var i = 0; i < 30 && !reached; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await _settle(tester);
        // 側欄的搜尋欄用自己的框，不畫外框。
        final inField =
            FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<TextField>() !=
            null;
        expect(
          ring,
          inField ? findsNothing : findsOneWidget,
          reason: 'step ${i + 1}',
        );
        reached = inQueue.evaluate().isNotEmpty && rows.evaluate().isNotEmpty;
      }
      expect(reached, isTrue);
    });

    testMac('selecting several brings up the action bar, and the menu acts on '
        'all of them in the order on screen', (tester) async {
      await startList(tester, desktop);
      Future<void> pick(String title) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(rowTitled(title));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await _settle(tester);
      }

      final bar = find.byType(SelectionActionBar);
      await pick('Song demo4');
      expect(bar, findsNothing);
      await pick('Song demo2');
      expect(bar, findsOneWidget);
      expect(find.text('已選擇 2 首'), findsOneWidget);

      await tester.tap(rowTitled('Song demo2'), buttons: kSecondaryButton);
      await _settle(tester);
      expect(find.text('已選擇 2 首'), findsNWidgets(2));
      expect(find.text('播放'), findsNothing);
      await tester.tap(find.text('加入佇列').last);
      await _settle(tester);
      expect(queue.calls, ['add demo2 demo4']);

      await tester.tap(find.descendant(of: bar, matching: find.text('下一首播放')));
      await _settle(tester);
      expect(queue.calls.last, 'next demo2 demo4');
      expect(bar, findsNothing);
    });

    for (final locale in AppLocale.values) {
      testMac('${locale.languageTag}: the action bar and the volume slider '
          'never overlap, whichever comes first, and neither moves', (
        tester,
      ) async {
        LocaleSettings.setLocaleSync(locale);
        final bar = find.byType(SelectionActionBar);
        final panel = find
            .ancestor(
              of: find.byKey(const Key('volume-slider')),
              matching: find.byType(Glass),
            )
            .first;
        for (final width in [
          600.0, 640.0, 680.0, 720.0, 800.0, 960.0, 1200.0, 1280.0, 1600.0, //
        ]) {
          for (final volumeFirst in [true, false]) {
            await startList(
              tester,
              Size(width, 560),
              playback: PlaybackState(
                track: ten().first,
                status: PlaybackStatus.paused,
                duration: const Duration(minutes: 3),
              ),
            );
            final reason = '$width, ${volumeFirst ? 'volume' : 'bar'} first';
            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await mouse.addPointer(location: Offset.zero);
            Future<void> hover() async {
              await mouse.moveTo(
                tester.getCenter(find.byKey(const Key('volume-button'))),
              );
              await _settle(tester);
            }

            Future<void> select() async {
              await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
              for (final title in ['Song demo1', 'Song demo2']) {
                await tester.tap(rowTitled(title));
              }
              await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
              await _settle(tester);
            }

            await (volumeFirst ? hover : select)();
            final first = tester.getRect(volumeFirst ? panel : bar);
            await (volumeFirst ? select : hover)();
            expect(bar, findsOneWidget, reason: reason);
            expect(panel, findsOneWidget, reason: reason);
            expect(
              tester.getRect(bar).overlaps(tester.getRect(panel)),
              isFalse,
              reason:
                  '$reason: ${tester.getRect(bar)} '
                  '${tester.getRect(panel)}',
            );
            expect(
              tester.getRect(volumeFirst ? panel : bar),
              first,
              reason: reason,
            );
            final all = tester.getRect(bar);
            expect(all.left, greaterThanOrEqualTo(0), reason: reason);
            expect(all.right, lessThanOrEqualTo(width), reason: reason);
            await mouse.removePointer();
            await tester.pumpWidget(const SizedBox());
          }
        }
      });
    }

    for (final range in [false, true]) {
      testMac('however the focus comes back to the charts, '
          '${range ? '⇧' : '⌘'} picks only what is clicked', (tester) async {
        Future<void> pick(List<String> titles) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          for (final title in titles) {
            await tester.tap(rowTitled(title), kind: PointerDeviceKind.mouse);
          }
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
          await _settle(tester);
        }

        Finder inBar(Finder what) => find.descendant(
          of: find.byType(SelectionActionBar),
          matching: what,
        );
        Future<void> cleared() async {
          await pick(['Song demo3', 'Song demo4']);
          await tester.tap(inBar(find.byTooltip('取消選取（Esc）')));
          await _settle(tester);
        }

        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await _settle(tester);
        }

        final ways = <WayBack>[
          (name: 'the × of the action bar', go: cleared, left: {}, from: null),
          (
            name: 'an action of the bar',
            go: () async {
              await pick(['Song demo3', 'Song demo4']);
              await tester.tap(inBar(find.text('加入佇列')));
            },
            left: {},
            from: null,
          ),
          (
            name: 'Esc',
            go: () async {
              await pick(['Song demo3']);
              await press(LogicalKeyboardKey.escape);
            },
            left: {},
            from: null,
          ),
          (
            name: 'a menu closed with Esc',
            go: () async {
              await tester.tap(
                rowTitled('Song demo3'),
                buttons: kSecondaryButton,
                kind: PointerDeviceKind.mouse,
              );
              await _settle(tester);
              await press(LogicalKeyboardKey.escape);
            },
            left: {'Song demo3'},
            from: 'Song demo3',
          ),
          (
            name: 'a menu closed by a click outside',
            go: () async {
              await tester.tap(
                rowTitled('Song demo3'),
                buttons: kSecondaryButton,
                kind: PointerDeviceKind.mouse,
              );
              await _settle(tester);
              await tester.tapAt(const Offset(1200, 700));
            },
            left: {'Song demo3'},
            from: 'Song demo3',
          ),
          (
            name: 'the volume slider came and went',
            go: () async {
              await cleared();
              final mouse = TestPointer(1, PointerDeviceKind.mouse);
              for (final to in [
                tester.getCenter(find.byKey(const Key('volume-button'))),
                const Offset(700, 400),
              ]) {
                await tester.sendEventToBinding(mouse.hover(to));
                await _settle(tester);
              }
            },
            left: {},
            from: null,
          ),
          (
            name: 'another page and back',
            go: () async {
              await cleared();
              await openDestination(tester, Destination.settings);
              await _settle(tester);
              await openDestination(tester, Destination.home);
            },
            left: {},
            from: null,
          ),
          (
            name: 'another app and back, after a key',
            go: () async {
              await cleared();
              await press(LogicalKeyboardKey.arrowRight);
              await switchApps(tester);
            },
            left: {},
            from: null,
          ),
          (
            name: 'another app and back, after Esc',
            go: () async {
              await pick(['Song demo3']);
              await press(LogicalKeyboardKey.escape);
              await switchApps(tester);
            },
            left: {},
            from: null,
          ),
          for (final esc in [true, false])
            (
              name: 'the player closed with ${esc ? 'Esc' : 'its button'}',
              go: () async {
                await cleared();
                await tester.tap(find.byKey(const Key('transport-open')));
                await _settle(tester);
                await _settle(tester);
                if (esc) {
                  await press(LogicalKeyboardKey.escape);
                } else {
                  await tester.tap(find.byKey(const Key('player-collapse')));
                }
                await _settle(tester);
              },
              left: {},
              from: null,
            ),
          (
            name: 'Space and a shortcut after clearing',
            go: () async {
              await cleared();
              await press(LogicalKeyboardKey.space);
            },
            left: {},
            from: null,
          ),
        ];
        for (final way in ways) {
          await startList(
            tester,
            desktop,
            playback: PlaybackState(
              track: track('q'),
              status: PlaybackStatus.paused,
              duration: const Duration(minutes: 3),
            ),
          );
          await expectOnlyPicked(
            tester,
            way,
            selected: () => {
              for (final row in tester.widgetList<TrackRow>(
                find.descendant(
                  of: find.byType(HomePage),
                  matching: find.byType(TrackRow),
                ),
              ))
                if (row.selected) row.track.title,
            },
            row: rowTitled,
            pick: ('Song demo6', 'Song demo7'),
            range: range,
            order: [for (var i = 1; i <= 9; i++) 'Song demo$i'],
          );
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    testMac('resizing across the width classes with a row selected keeps the '
        'semantics intact and the menu key working', (tester) async {
      final semantics = tester.ensureSemantics();
      await startList(tester, desktop);
      await tabToCharts(tester);

      for (final widths in [
        [for (var w = 1240.0; w >= 1160; w -= 8) w],
        [for (var w = 1160.0; w <= 1240; w += 8) w],
      ]) {
        for (final width in widths) {
          tester.view.physicalSize = Size(width, 800);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await _settle(tester);
        expect(
          tester.getSemantics(
            find.bySemanticsLabel(RegExp('Song demo1')).first,
          ),
          isSemantics(isFocusable: true, isFocused: true),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
        await _settle(tester);
        expect(find.text('加入佇列'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);
      }
      semantics.dispose();
    });
  });

  testMac(
    'growing the window until the page scrolls back leaves only the large '
    'title',
    (tester) async {
      await start(
        tester,
        const Size(720, 560),
        sources: [ready('demo')],
        recent: ten(),
      );
      final page = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(HomePage),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      page.jumpTo(page.maxScrollExtent);
      await _settle(tester);
      final small = find.descendant(
        of: find.byType(HomePage),
        matching: find.text('首頁'),
      );
      expect(opacityAbove(tester, small.last), 1);

      tester.view.physicalSize = Size(720, 560 + page.maxScrollExtent - 20);
      await _settle(tester);
      expect(page.pixels, 20);
      expect(small, findsNWidgets(2));
      expect(opacityAbove(tester, small.last), 0);
    },
  );

  /// 同一個音源的榜從骨架換成內容時交叉淡出，減少動態效果時照樣。
  group('skeleton to chart', () {
    for (final reduced in [false, true]) {
      testMac('cross-fades${reduced ? ' (reduced motion)' : ''}', (
        tester,
      ) async {
        await start(
          tester,
          desktop,
          sources: [missing('demo')],
          reduceMotion: reduced,
        );
        charts.show(ChartsState(charts: [ready('demo')]));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(opacityAbove(tester, skeleton(1)), inExclusiveRange(0, 1));
        expect(
          opacityAbove(tester, find.text('Song demo1')),
          inExclusiveRange(0, 1),
        );
        await _settle(tester);
        expect(skeleton(1), findsNothing);
        expect(opacityAbove(tester, find.text('Song demo1')), 1);
      });
    }
  });

  group('recently played', () {
    final twelve = [for (var i = 1; i <= 12; i++) track('r$i')];
    final title = find.text('最近播放');
    Finder recentRows() => find.byWidgetPredicate(
      (w) => w is TrackRow && w.track.ref.trackId.startsWith('r'),
    );
    void hear(WidgetTester tester, Track track) =>
        ProviderScope.containerOf(tester.element(find.byType(HomePage)))
            .read(playHistoryProvider.notifier)
            .record(track);

    testMac('is not there before anything was heard', (tester) async {
      await start(tester, desktop);
      expect(title, findsNothing);
    });

    for (final (size, columns, count) in [
      (const Size(720, 560), 2, 8),
      (const Size(1440, 900), 3, 9),
      (const Size(2060, 900), 4, 8),
    ]) {
      testMac('$size: $count in $columns columns, across then down, below the '
          'charts', (tester) async {
        await start(tester, size, recent: twelve);
        expect(recentRows(), findsNWidgets(count));
        Offset at(int n) => tester.getTopLeft(rowTitled('Song r$n'));
        expect({for (var i = 1; i <= count; i++) at(i).dx}, hasLength(columns));
        expect(at(2).dy, at(1).dy);
        expect(at(columns + 1).dx, at(1).dx);
        expect(
          tester.getTopLeft(title).dy,
          greaterThan(tester.getBottomLeft(find.byType(ChartCard)).dy),
        );
      });
    }

    testWidgets('a phone lists six', (tester) async {
      await start(tester, phone, recent: twelve);
      expect(recentRows(), findsNWidgets(6));
    });

    testMac('clicking one plays it temporarily', (tester) async {
      await start(tester, desktop, recent: twelve);
      await tester.tap(rowTitled('Song r2'));
      await tester.pump();
      expect(queue.calls, ['temporary r2']);
    });

    testMac('selecting with the keyboard in one list lets go of the other', (
      tester,
    ) async {
      await start(tester, desktop, recent: [track('r1')]);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(rowTitled('Song demo1'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await _settle(tester);
      await tester.tap(rowTitled('Song r1'), buttons: kSecondaryButton);
      await _settle(tester);
      expect(
        [
          for (final row in tester.widgetList<TrackRow>(find.byType(TrackRow)))
            if (row.selected) row.track.title,
        ],
        ['Song r1'],
      );
    });

    testMac('a song selected in both places is added once', (tester) async {
      await start(tester, desktop, recent: [track('demo1')]);
      final both = rowTitled('Song demo1');
      expect(both, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(both.at(i));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await _settle(tester);
      }
      expect(find.byType(SelectionActionBar), findsOneWidget);
      await tester.tap(find.text('加入佇列'));
      await _settle(tester);
      expect(queue.calls, ['add demo1']);
    });

    for (final reduced in [false, true]) {
      testMac(
        'the first song heard ${reduced ? 'fades in (reduced motion)' : 'makes room step by step'}',
        (tester) async {
          await start(tester, desktop, reduceMotion: reduced);
          hear(tester, track('r1'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 140));
          if (reduced) {
            expect(
              opacityAbove(tester, find.text('Song r1')),
              inExclusiveRange(0, 1),
            );
          } else {
            final box = find.ancestor(
              of: find.byType(RecentSection),
              matching: find.byKey(const Key('expanding-rows-size')),
            );
            final midway = tester.getSize(box).height;
            await _settle(tester);
            expect(midway, inExclusiveRange(0, tester.getSize(box).height));
          }
          await _settle(tester);
          expect(title, findsOneWidget);
        },
      );
    }

    testMac('a song heard again moves to the front with a cross-fade', (
      tester,
    ) async {
      await start(tester, desktop, recent: twelve.take(3).toList());
      hear(tester, track('r3'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(
        opacityAbove(tester, find.text('Song r3').first),
        inExclusiveRange(0, 1),
      );
      await _settle(tester);
      expect(recentRows(), findsNWidgets(3));
      Offset at(int n) => tester.getTopLeft(rowTitled('Song r$n'));
      expect(at(3).dx, lessThan(at(1).dx));
    });
  });
}

/// 桌面密度（macOS）的測試；跑完由框架還原平台。
void testMac(String description, WidgetTesterCallback body) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.macOS),
);

class _FakeCharts extends Charts {
  _FakeCharts(this._initial);

  final ChartsState _initial;
  final refreshes = <Object?>[];
  int staleChecks = 0;

  @override
  ChartsState build() => _initial;

  void show(ChartsState next) => state = next;

  @override
  Future<void> refreshStale() async => staleChecks++;

  @override
  Future<void> refresh({ChartRef? only, Set<String>? sources}) async =>
      refreshes.add(only ?? sources);
}

class _FakeQueue extends QueueController {
  _FakeQueue(this._initial);

  final Queue _initial;
  final calls = <String>[];

  @override
  Queue build() => _initial;

  @override
  Future<void> playTemporarily(Track track) async =>
      calls.add('temporary ${track.ref.trackId}');

  @override
  Future<void> playAt(int index) async => calls.add('playAt $index');

  @override
  Future<void> add(List<Track> tracks) async =>
      calls.add('add ${_ids(tracks)}');

  @override
  Future<void> playNext(List<Track> tracks) async =>
      calls.add('next ${_ids(tracks)}');

  static String _ids(List<Track> tracks) =>
      tracks.map((track) => track.ref.trackId).join(' ');
}

class _FixedPlayback extends Playback {
  _FixedPlayback(this._state);

  final PlaybackState _state;
  int playPauses = 0;

  @override
  PlaybackState? build() => _state;

  @override
  Future<void> playPause() async => playPauses++;

  @override
  void preloadNext(Track? track) {}
}

class _FixedTemporary extends TemporaryPlayHolder {
  _FixedTemporary(this._initial);

  final TemporaryPlay? _initial;

  @override
  TemporaryPlay? build() => _initial;
}

/// 等過場跑完（1 秒）；不用 pumpAndSettle：等化器與轉圈一直在動。
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// [finder] 外面所有淡入淡出相乘的透明度。
double opacityAbove(WidgetTester tester, Finder finder) => tester
    .widgetList<FadeTransition>(
      find.ancestor(of: finder, matching: find.byType(FadeTransition)),
    )
    .fold(1.0, (value, fade) => value * fade.opacity.value);
