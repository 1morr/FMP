import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/selection_action_bar.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/chart_section.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:material_ui/material_ui.dart';

import '../support/a11y.dart';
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
    String manifest(String id, String name) => jsonEncode({
      'id': id,
      'name': name,
      'version': '1.0.0',
      'capabilities': ['charts', 'listParts'],
      'chartTitle': {'en': '$name chart', 'zh-TW': '$name 排行榜'},
      'domains': ['api.example.com'],
    });
    host = PluginHost(
      bundles: [
        PluginBundle(manifest: manifest('demo', 'Demo'), code: ''),
        PluginBundle(manifest: manifest('other', 'Other'), code: ''),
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
    List<Track>? tracks,
    Duration age = const Duration(minutes: 5),
    AppError? error,
  }) => SourceChart(
    manifest: manifestOf(id),
    chart: Chart(tracks: tracks ?? ten(id), fetchedAt: now.subtract(age)),
    error: error,
  );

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
          : ChartsState(sources: sources ?? [ready('demo')]),
    );
    queue = _FakeQueue(initialQueue);
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          pluginHostProvider.overrideWith((_) => host),
          chartsProvider.overrideWith(() => charts),
          chartsClockProvider.overrideWithValue(() => now),
          savedPlayHistoryProvider.overrideWithValue(recent),
          queueProvider.overrideWith(() => queue),
          if (playback != null)
            playbackProvider.overrideWith(() => _FixedPlayback(playback)),
          temporaryPlayProvider.overrideWith(() => _FixedTemporary(temporary)),
        ],
      ),
    );
    await _settle(tester);
  }

  Finder rowTitled(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byWidgetPredicate((w) => w is TrackRow),
  );

  /// 骨架的一列。
  Finder skeleton(int rank) => find.byKey(ValueKey(('chart skeleton', rank)));

  /// 畫面上分成幾欄：同一行有幾首。
  int columnsOf(WidgetTester tester) => {
    for (final row in find.byType(TrackRow).evaluate())
      tester.getTopLeft(find.byWidget(row.widget)).dx,
  }.length;

  final twenty = [for (var i = 1; i <= 20; i++) track('demo$i')];

  group('phone', () {
    testWidgets('shows the top 5 under the chart title and expands the rest '
        'in place', (tester) async {
      await start(tester, phone, sources: [ready('demo', tracks: twenty)]);

      expect(find.text('Demo 排行榜'), findsOneWidget);
      expect(find.text('Song demo5'), findsOneWidget);
      expect(find.text('Song demo6'), findsNothing);

      // 捲上來，別讓 dock 蓋住。
      await tester.drag(find.text('Song demo3'), const Offset(0, -300));
      await _settle(tester);
      await tester.tap(find.text('顯示第 6–20 名'));
      await _settle(tester);
      expect(find.text('Song demo20'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('收起'), 300);
      await tester.drag(find.text('Song demo18'), const Offset(0, -200));
      await _settle(tester);
      await tester.tap(find.text('收起'));
      await _settle(tester);
      expect(find.text('Song demo6'), findsNothing);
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

    testWidgets('every source has its own section', (tester) async {
      await start(tester, phone, sources: [ready('demo'), ready('other')]);

      expect(find.text('Demo 排行榜'), findsOneWidget);
      expect(find.text('Other 排行榜'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Other 排行榜')).dy,
        greaterThan(tester.getBottomLeft(find.text('Song demo5')).dy),
      );
    });

    testWidgets('while loading the ranks show with skeleton rows', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        sources: [SourceChart(manifest: manifestOf('demo'), loading: true)],
      );
      expect(find.text('Demo 排行榜'), findsOneWidget);
      expect(skeleton(5), findsOneWidget);
      expect(skeleton(6), findsNothing);
    });

    testWidgets('while the plugins are still loading there are skeleton rows', (
      tester,
    ) async {
      await start(tester, phone, starting: true);
      expect(skeleton(5), findsOneWidget);
    });

    testWidgets('a source that failed without a saved chart shows why and '
        'retries only itself', (tester) async {
      await start(
        tester,
        phone,
        sources: [
          SourceChart(
            manifest: manifestOf('other'),
            error: const RateLimited(),
          ),
          ready('demo'),
        ],
      );

      expect(find.text('Other 的榜載入不了'), findsOneWidget);
      expect(find.text('請求太頻繁，被 Other 限流。'), findsOneWidget);
      expect(find.text('Song demo1'), findsOneWidget);
      await tester.tap(find.text('重試'));
      expect(charts.refreshes, ['other']);
    });

    for (final (name, age, error, note) in [
      (
        'offline',
        const Duration(hours: 3),
        const NetworkError(),
        '沒有網路 · 這是 3 小時前的榜',
      ),
      (
        'rate limited',
        const Duration(minutes: 90),
        const RateLimited(),
        'Demo 的榜更新不了 · 這是 1 小時前的榜',
      ),
    ]) {
      testWidgets('$name with a saved chart keeps showing it and says how old '
          'it is', (tester) async {
        await start(
          tester,
          phone,
          sources: [ready('demo', age: age, error: error)],
        );
        expect(find.text(note), findsOneWidget);
        expect(find.text('Song demo1'), findsOneWidget);
      });
    }

    testWidgets('never loaded and offline is one card for every source', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        sources: [
          for (final id in ['demo', 'other'])
            SourceChart(manifest: manifestOf(id), error: const NetworkError()),
        ],
      );

      expect(find.text('沒有網路，排行榜載入不了'), findsOneWidget);
      expect(find.text('Other 排行榜'), findsNothing);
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

    testWidgets('⋮, the expand button and retry take 44 tall taps', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await start(
        tester,
        phone,
        sources: [
          SourceChart(manifest: manifestOf('other'), error: const NotFound()),
          ready('demo'),
        ],
      );
      await expectAccessible(tester, touch: true);
      semantics.dispose();
    });

    for (final reduced in [false, true]) {
      testWidgets('expanding ${reduced ? 'fades' : 'grows in place'}'
          '${reduced ? ' with reduced motion' : ''}', (tester) async {
        await start(tester, phone, reduceMotion: reduced);
        expect(
          find.descendant(
            of: find.byType(ChartSection),
            matching: find.byType(AnimatedSize),
          ),
          reduced ? findsNothing : findsOneWidget,
        );
      });
    }
  });

  group('columns', () {
    for (final (size, columns) in const [
      (Size(720, 560), 1),
      (Size(960, 720), 2),
      (Size(1280, 800), 3),
      (Size(2560, 1440), 4),
    ]) {
      testMac('${size.width.toInt()} wide: $columns columns of 5', (
        tester,
      ) async {
        await start(tester, size, sources: [ready('demo', tracks: twenty)]);
        expect(columnsOf(tester), columns);
        expect(find.byType(TrackRow), findsNWidgets(columns * 5));
        if (columns > 1) {
          // 先直後橫：第 6 名在第 1 名右邊、同一行。
          final first = tester.getTopLeft(rowTitled('Song demo1'));
          final sixth = tester.getTopLeft(rowTitled('Song demo6'));
          expect(sixth.dy, first.dy);
          expect(sixth.dx, greaterThan(first.dx));
        }
      });
    }

    testMac('a row is 62 high whether its title takes one line or two', (
      tester,
    ) async {
      final long = Track(
        ref: const TrackRef(pluginId: 'demo', trackId: 'long'),
        title: 'Song ${'long title ' * 12}',
        author: 'Artist',
      );
      await start(
        tester,
        desktop,
        sources: [
          ready('demo', tracks: [long, ...ten().skip(1)]),
        ],
      );
      expect(tester.getSize(find.text(long.title)).height, 34);
      for (final row in find.byType(TrackRow).evaluate()) {
        expect(row.size!.height, 62);
      }
    });

    testMac('the title, the section title and the covers share a left edge', (
      tester,
    ) async {
      await start(tester, desktop);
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
      expect(tester.getTopLeft(find.text('Demo 排行榜')).dx, left);
      expect(tester.getTopLeft(find.text('1')).dx, left);
    });
  });

  group('mouse', () {
    testMac('one click plays; ⌘ or ⇧ click only selects', (tester) async {
      await start(tester, desktop);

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
      await start(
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
      await start(tester, desktop);
      await tester.tap(find.text('Song demo2'), buttons: kSecondaryButton);
      await _settle(tester);
      expect(find.text('加入佇列'), findsOneWidget);
      expect(queue.calls, isEmpty);
    });
  });

  testMac('the row that is loading shows a ring', (tester) async {
    await start(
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

    bool onCharts() => FocusManager.instance.primaryFocus?.debugLabel == 'home';

    /// 按 Tab 走到榜上；走不到就失敗，不會一直按。
    Future<void> tabToCharts(WidgetTester tester) async {
      for (var i = 0; i < 30 && !onCharts(); i++) {
        await tab(tester);
      }
      expect(onCharts(), isTrue, reason: 'Tab never reached the charts');
    }

    testMac('Tab selects the first row with a ring, ↓ goes across the columns '
        'and ↩ plays', (tester) async {
      await start(tester, desktop);
      await tabToCharts(tester);
      expectRingInSight(tester, rowTitled('Song demo1'));

      for (var i = 0; i < 5; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expectRingInSight(tester, rowTitled('Song demo6'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(queue.calls, ['temporary demo6', 'temporary demo5']);
    });

    testMac('↓ stops at the last row on screen in a single column, and '
        'reaches the rest once expanded', (tester) async {
      await start(tester, const Size(720, 900));
      await tabToCharts(tester);
      Future<void> down(int times) async {
        for (var i = 0; i < times; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
        }
      }

      await down(7);
      expectRingInSight(tester, rowTitled('Song demo5'));
      await tester.tap(find.text('顯示第 6–10 名'));
      await tester.pumpAndSettle();
      await tabToCharts(tester);
      await down(1);
      expectRingInSight(tester, rowTitled('Song demo6'));
    });

    for (final size in const [Size(720, 560), desktop]) {
      testMac('${size.width.toInt()} x ${size.height.toInt()}: Tab leaves the '
          'charts, comes back round, and every stop shows one ring', (
        tester,
      ) async {
        await start(tester, size);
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
        sources: [
          SourceChart(manifest: manifestOf('demo'), error: const NotFound()),
        ],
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
      expect(charts.refreshes, ['demo']);
    });

    testMac('Tab leaves the charts, walks everything with one ring at every '
        'step, and reaches the queue', (tester) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      await start(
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
      await start(tester, desktop);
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
            await start(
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
          await start(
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
            order: [for (var i = 1; i <= 10; i++) 'Song demo$i'],
          );
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    testMac('resizing across the width classes with a row selected keeps the '
        'semantics intact and the menu key working', (tester) async {
      final semantics = tester.ensureSemantics();
      await start(tester, desktop);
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
      await start(tester, const Size(720, 560));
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
          sources: [SourceChart(manifest: manifestOf('demo'))],
          reduceMotion: reduced,
        );
        charts.show(ChartsState(sources: [ready('demo')]));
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
    final eight = [for (var i = 1; i <= 8; i++) track('r$i')];
    final title = find.text('最近播放');
    Finder recentRows() => find.byWidgetPredicate(
      (w) => w is TrackRow && w.track.ref.trackId.startsWith('r'),
    );
    void hear(WidgetTester tester, Track track) =>
        ProviderScope.containerOf(tester.element(find.byType(HomePage)))
            .read(playHistoryProvider.notifier)
            .record(track);

    testMac('is not there before anything was heard, and leaves no gap', (
      tester,
    ) async {
      await start(tester, desktop);
      expect(title, findsNothing);
      final heading = find.descendant(
        of: find.byType(HomePage),
        matching: find.text('首頁'),
      );
      expect(
        tester.getTopLeft(find.text('Demo 排行榜')).dy -
            tester.getBottomLeft(heading.first).dy,
        lessThan(32),
      );
    });

    // 欄數、每欄幾首：三欄以上 2 首，不到三欄 3 首。
    for (final (size, columns, rows) in [
      (const Size(720, 560), 1, 3),
      (const Size(1000, 800), 2, 3),
      (const Size(1440, 900), 3, 2),
      (const Size(2060, 1149), 4, 2),
    ]) {
      testMac('$size: $columns columns of $rows, down then across, above the '
          'charts', (tester) async {
        await start(tester, size, recent: eight);
        expect(recentRows(), findsNWidgets(columns * rows));
        Offset at(int n) => tester.getTopLeft(rowTitled('Song r$n'));
        expect({
          for (var i = 1; i <= columns * rows; i++) at(i).dx,
        }, hasLength(columns));
        expect(at(2).dx, at(1).dx);
        expect(at(2).dy, greaterThan(at(1).dy));
        expect(at(rows + 1 > columns * rows ? 1 : rows + 1).dy, at(1).dy);
        expect(
          tester.getTopLeft(title).dx,
          tester.getTopLeft(find.text('Demo 排行榜')).dx,
        );
        expect(
          tester.getTopLeft(title).dy,
          lessThan(tester.getTopLeft(find.text('Demo 排行榜')).dy),
        );
      });
    }

    testWidgets('a phone lists three', (tester) async {
      await start(tester, phone, recent: eight);
      expect(recentRows(), findsNWidgets(3));
    });

    testMac('clicking one plays it temporarily', (tester) async {
      await start(tester, desktop, recent: eight);
      await tester.tap(rowTitled('Song r2'));
      await tester.pump();
      expect(queue.calls, ['temporary r2']);
    });

    testMac('the arrow keys walk from the recent ones into the chart, also '
        'when a song is in both', (tester) async {
      final both = track('demo1');
      await start(tester, desktop, recent: [both]);
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await _settle(tester);
      }

      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      Iterable<int?> focused() => tester
          .widgetList<TrackRow>(find.byType(TrackRow))
          .where((row) => row.focused)
          .map((row) => row.rank);
      for (var i = 0; i < 10 && focused().isEmpty; i++) {
        await press(LogicalKeyboardKey.tab);
      }
      // 名次是 null 的是最近播放那一列。
      expect(focused(), [null]);
      await press(LogicalKeyboardKey.arrowDown);
      expect(focused(), [1]);
      await press(LogicalKeyboardKey.arrowDown);
      expect(focused(), [2]);
      await press(LogicalKeyboardKey.arrowUp);
      await press(LogicalKeyboardKey.arrowUp);
      expect(focused(), [null]);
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
        'the first song heard makes room${reduced ? ' by fading '
                  '(reduced motion)' : ' step by step'}',
        (tester) async {
          await start(tester, desktop, reduceMotion: reduced);
          double chart() => tester.getTopLeft(find.text('Demo 排行榜')).dy;
          final before = chart();
          hear(tester, track('r1'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 140));
          final midway = chart();
          if (reduced) {
            expect(
              opacityAbove(tester, find.text('Song r1')),
              inExclusiveRange(0, 1),
            );
          }
          await _settle(tester);
          expect(title, findsOneWidget);
          expect(chart(), greaterThan(before));
          if (!reduced) expect(midway, inExclusiveRange(before, chart()));
        },
      );
    }

    testMac('a song heard again moves to the front with a cross-fade', (
      tester,
    ) async {
      await start(tester, desktop, recent: eight.take(3).toList());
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
      expect(at(3).dy, lessThan(at(1).dy));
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
  final refreshes = <String?>[];
  int staleChecks = 0;

  @override
  ChartsState build() => _initial;

  void show(ChartsState next) => state = next;

  @override
  Future<void> refreshStale() async => staleChecks++;

  @override
  Future<void> refresh({String? only}) async => refreshes.add(only);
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
