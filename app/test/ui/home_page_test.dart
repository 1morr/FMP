import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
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
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/home/chart_rows.dart';
import 'package:fmp/ui/now_playing/transport_bar.dart';
import 'package:fmp/ui/queue/queue_page.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/shell/nav_rail.dart';
import 'package:fmp/ui/shell/side_bar.dart';
import 'package:material_ui/material_ui.dart';

import '../support/focus.dart';
import '../support/motion.dart' as motion;

/// 首頁（`docs/design/home.html`）：近期熱門的各種狀態、繼續聽、四種版面與
/// 無障礙。排行榜的狀態由測試直接給（抓榜與快取在 `test/charts/`），插件只
/// 用來給 manifest，不會被呼叫。
void main() {
  const phone = Size(390, 844);
  const tablet = Size(820, 1180);
  const window = Size(1000, 760);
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
    matching: find.byWidgetPredicate(
      (w) => w is HomeTouchRow || w is ChartDeskRow,
    ),
  );

  group('phone', () {
    testWidgets('shows the top 5 of the chart under its title and expands to '
        '10 in place', (tester) async {
      await start(tester, phone);

      expect(find.text('近期熱門'), findsOneWidget);
      expect(find.text('Demo 排行榜 · 前 10 名'), findsOneWidget);
      expect(find.text('Song demo5'), findsOneWidget);
      expect(find.text('Song demo6'), findsNothing);

      await tester.tap(find.text('顯示第 6–10 名'));
      await _settle(tester);
      expect(find.text('Song demo10'), findsOneWidget);

      // 「收起」在第 10 名下面，捲上來才不被 dock 蓋住。
      await tester.drag(find.text('Song demo5'), const Offset(0, -300));
      await _settle(tester);
      await tester.tap(find.text('收起'));
      await _settle(tester);
      expect(find.text('Song demo6'), findsNothing);
    });

    testWidgets('asks for stale charts every time it shows', (tester) async {
      await start(tester, phone);
      expect(charts.staleChecks, 1);
    });

    testWidgets('tapping a ranked track plays it temporarily', (tester) async {
      await start(tester, phone);

      await tester.tap(find.text('Song demo2'));
      await tester.pump();

      expect(queue.calls, ['temporary demo2']);
    });

    testWidgets('a source chip switches to its chart and stays chosen', (
      tester,
    ) async {
      await start(tester, phone, sources: [ready('demo'), ready('other')]);

      await tester.tap(find.text('Other'));
      await _settle(tester);
      expect(find.text('Other 排行榜 · 前 10 名'), findsOneWidget);
      expect(find.text('Song other1'), findsOneWidget);
      expect(find.text('Song demo1'), findsNothing);
    });

    testWidgets('while loading the ranks show with skeleton rows', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        sources: [SourceChart(manifest: manifestOf('demo'), loading: true)],
      );

      expect(find.byType(ChartSkeletonRow), findsNWidgets(5));
      expect(find.text('Demo 排行榜 · 前 10 名'), findsOneWidget);
    });

    testWidgets('while the plugins are still loading the section shows '
        'skeleton rows', (tester) async {
      await start(tester, phone, starting: true);

      expect(find.text('近期熱門'), findsOneWidget);
      expect(find.byType(ChartSkeletonRow), findsNWidgets(5));
    });

    testWidgets('a source that failed without a saved chart shows why and '
        'retries only itself', (tester) async {
      await start(
        tester,
        phone,
        sources: [
          ready('demo'),
          SourceChart(
            manifest: manifestOf('other'),
            error: const RateLimited(),
          ),
        ],
      );

      await tester.tap(find.text('Other'));
      await _settle(tester);
      expect(find.text('Other 的榜載入不了'), findsOneWidget);
      expect(find.text('請求太頻繁，被 Other 限流。其他音源照常顯示。'), findsOneWidget);

      await tester.tap(find.text('重試'));
      expect(charts.refreshes, ['other']);
    });

    testWidgets('offline with a saved chart keeps showing it and says how old '
        'it is', (tester) async {
      await start(
        tester,
        phone,
        sources: [
          ready(
            'demo',
            age: const Duration(hours: 3),
            error: const NetworkError(),
          ),
        ],
      );

      expect(find.text('沒有網路 · 這是 3 小時前的榜'), findsOneWidget);
      expect(find.text('Song demo1'), findsOneWidget);
    });

    testWidgets('another failure with a saved chart names the source', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        sources: [
          ready(
            'demo',
            age: const Duration(minutes: 90),
            error: const RateLimited(),
          ),
        ],
      );

      expect(find.text('Demo 的榜更新不了 · 這是 1 小時前的榜'), findsOneWidget);
    });

    testWidgets('never loaded and offline is one card without chips', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        sources: [
          SourceChart(
            manifest: manifestOf('demo'),
            error: const NetworkError(),
          ),
          SourceChart(
            manifest: manifestOf('other'),
            error: const NetworkError(),
          ),
        ],
      );

      expect(find.text('沒有網路，排行榜載入不了'), findsOneWidget);
      expect(find.text('Other'), findsNothing);
      await tester.tap(find.text('重試'));
      expect(charts.refreshes, [null]);
    });

    testWidgets('without a source that declares charts there is no section', (
      tester,
    ) async {
      await start(tester, phone, sources: const []);
      expect(find.text('近期熱門'), findsNothing);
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

    testWidgets('a multi-part video shows its part count without an expand '
        'arrow', (tester) async {
      await start(
        tester,
        phone,
        sources: [
          ready('demo', tracks: [track('multi', parts: 3), ...ten().skip(1)]),
        ],
      );

      expect(find.text('3P'), findsOneWidget);
      expect(find.byTooltip('展開分 P'), findsNothing);
    });
  });

  group('continue listening', () {
    final upNext = Queue.empty
        .add([track('q1'), track('q2'), track('q3'), track('q4'), track('q5')])
        .jumpTo(0);

    testWidgets('shows what is playing, its place and the next 3; a next '
        'track plays from there', (tester) async {
      await start(tester, phone, initialQueue: upNext);
      await tester.scrollUntilVisible(find.text('Song q4'), 200);

      expect(find.text('繼續聽'), findsOneWidget);
      expect(find.text('第 1 / 5 首'), findsOneWidget);
      expect(find.text('Song q5'), findsNothing);

      // 捲上來，別讓 dock 蓋住。
      await tester.drag(find.text('Song q3'), const Offset(0, -200));
      await _settle(tester);
      await tester.tap(find.text('Song q3'));
      expect(queue.calls, ['playAt 2']);
    });

    testWidgets('the queue link opens the queue tab', (tester) async {
      await start(tester, phone, initialQueue: upNext);
      await tester.scrollUntilVisible(find.text('Song q4'), 200);

      await tester.tap(find.text('佇列').last);
      await _settle(tester);
      expect(find.byType(QueuePage), findsOneWidget);
    });

    testWidgets('during temporary play says where it goes back to', (
      tester,
    ) async {
      final playing = upNext.jumpTo(1);
      await start(
        tester,
        phone,
        initialQueue: playing,
        temporary: TemporaryPlay.start(
          [track('t')],
          previous: null,
          leaving: playing.current,
          position: Duration.zero,
        ),
      );
      await tester.scrollUntilVisible(find.text('Song q3'), 200);

      expect(find.text('臨時播放 · 播完回到佇列第 2 首'), findsOneWidget);
    });

    testWidgets('an empty queue has no section', (tester) async {
      await start(tester, phone);
      expect(find.text('繼續聽'), findsNothing);
    });
  });

  /// 骨架排成兩欄：第 6 名在第 1 名右邊、同一行。
  void expectSkeletonInTwoColumns(WidgetTester tester) {
    Offset rank(int n) =>
        tester.getTopLeft(find.widgetWithText(ChartSkeletonRow, '$n'));
    expect(rank(6).dy, rank(1).dy);
    expect(rank(6).dx, greaterThan(rank(1).dx));
  }

  /// 榜上那一列的曲名；同一首在下面的封面列也有一個。
  Finder inChart(String title) => find.descendant(
    of: find.byType(ChartDeskRow),
    matching: find.text(title),
  );

  group('wide', () {
    final playing = Queue.empty.add([track('q1'), track('q2')]).jumpTo(0);

    testMac('one column per source, all expanding together', (tester) async {
      await start(tester, desktop, sources: [ready('demo'), ready('other')]);

      expect(find.text('· Demo 排行榜'), findsOneWidget);
      expect(find.text('· Other 排行榜'), findsOneWidget);
      final demo = tester.getTopLeft(rowTitled('Song demo1'));
      final other = tester.getTopLeft(rowTitled('Song other1'));
      expect(other.dy, demo.dy);
      expect(other.dx, greaterThan(demo.dx));
      expect(inChart('Song other6'), findsNothing);

      await tester.tap(find.text('顯示第 6–10 名'));
      await _settle(tester);
      expect(inChart('Song demo6'), findsOneWidget);
      expect(inChart('Song other6'), findsOneWidget);
      // 第 10 名的兩位數不折成兩行（名次欄只有 14 寬）。
      expect(tester.getSize(find.text('10').first).height, lessThan(20));
    });

    // 只有一個音源宣告 `charts` 時照中寬度把 10 名排成兩欄（票 18b）。
    testMac('one source shows its 10 as 1–5 and 6–10 side by side without '
        'chips or an expand button', (tester) async {
      await start(tester, desktop);

      expect(find.text('Demo'), findsOneWidget);
      expect(find.text('· Demo 排行榜'), findsOneWidget);
      final first = tester.getTopLeft(rowTitled('Song demo1'));
      final sixth = tester.getTopLeft(rowTitled('Song demo6'));
      expect(sixth.dy, first.dy);
      expect(sixth.dx, greaterThan(first.dx));
      expect(inChart('Song demo10'), findsOneWidget);
      expect(find.text('顯示第 6–10 名'), findsNothing);
      expect(find.byType(FilterChipButton), findsNothing);
    });

    testMac('one source loading shows 10 skeleton rows in two columns', (
      tester,
    ) async {
      await start(
        tester,
        desktop,
        sources: [SourceChart(manifest: manifestOf('demo'), loading: true)],
      );

      expect(find.byType(ChartSkeletonRow), findsNWidgets(10));
      expectSkeletonInTwoColumns(tester);
      expect(find.text('· Demo 排行榜'), findsOneWidget);
    });

    testMac('while the plugins are still loading the skeleton is 10 rows in '
        'two columns, as for one source', (tester) async {
      await start(tester, desktop, starting: true);

      expect(find.text('近期熱門'), findsOneWidget);
      expect(find.byType(ChartSkeletonRow), findsNWidgets(10));
      expectSkeletonInTwoColumns(tester);
    });

    testMac('when the plugins finish loading with two sources the skeleton '
        'cross-fades into one column per source', (tester) async {
      await start(tester, desktop, starting: true);

      charts.show(ChartsState(sources: [ready('demo'), ready('other')]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // 交叉淡出的中途：骨架與兩欄的榜都在，各自半透明。
      expect(find.byType(ChartSkeletonRow), findsNWidgets(10));
      expect(find.text('· Other 排行榜'), findsOneWidget);
      expect(
        opacityAbove(tester, find.byType(ChartSkeletonRow).first),
        inExclusiveRange(0, 1),
      );

      await _settle(tester);
      expect(find.byType(ChartSkeletonRow), findsNothing);
      expect(inChart('Song other1'), findsOneWidget);
    });

    testMac('one source that failed without a saved chart says why and '
        'retries itself', (tester) async {
      await start(
        tester,
        desktop,
        sources: [
          SourceChart(manifest: manifestOf('demo'), error: const RateLimited()),
        ],
      );

      expect(find.text('Demo 的榜載入不了'), findsOneWidget);
      await tester.tap(find.text('重試 Demo'));
      expect(charts.refreshes, ['demo']);
    });

    testMac('one source with a saved chart it could not update keeps both '
        'columns and says how old it is', (tester) async {
      await start(
        tester,
        desktop,
        sources: [
          ready(
            'demo',
            age: const Duration(hours: 3),
            error: const NetworkError(),
          ),
        ],
      );

      expect(find.text('沒有網路 · 這是 3 小時前的榜'), findsOneWidget);
      final first = tester.getTopLeft(rowTitled('Song demo1'));
      final sixth = tester.getTopLeft(rowTitled('Song demo6'));
      expect(sixth.dy, first.dy);
    });

    testMac('one source never loaded and offline is one block that retries '
        'everything', (tester) async {
      await start(
        tester,
        desktop,
        sources: [
          SourceChart(
            manifest: manifestOf('demo'),
            error: const NetworkError(),
          ),
        ],
      );

      expect(find.text('沒有網路，排行榜載入不了'), findsOneWidget);
      expect(find.byType(ChartSkeletonRow), findsNothing);
      await tester.tap(find.text('重試'));
      expect(charts.refreshes, [null]);
    });

    testMac('with one source the arrow keys go from 5 across to 6 and back', (
      tester,
    ) async {
      await start(tester, desktop);
      await tester.tap(inChart('Song demo5'));
      await tester.pump(const Duration(milliseconds: 400));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);

      expect(queue.calls, ['temporary demo6', 'temporary demo5']);
    });

    testMac('continue listening shows only with the detail panel '
        'collapsed', (tester) async {
      await start(tester, desktop, initialQueue: playing);
      expect(find.text('繼續聽'), findsNothing);

      await tester.tap(find.byTooltip('收起面板'));
      await _settle(tester);
      expect(find.text('繼續聽'), findsOneWidget);
    });

    testMac('a click selects, a double click or Enter plays', (tester) async {
      await start(tester, desktop);

      await tester.tap(inChart('Song demo2'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(queue.calls, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(queue.calls, ['temporary demo2']);

      await tester.tap(inChart('Song demo3'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(inChart('Song demo3'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(queue.calls.last, 'temporary demo3');
    });

    testMac('arrow keys move the selection and Enter plays it', (tester) async {
      await start(tester, desktop);
      await tester.tap(inChart('Song demo1'));
      await tester.pump(const Duration(milliseconds: 400));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);

      expect(queue.calls, ['temporary demo2']);
    });

    testMac('Tab into the chart selects the first row and draws the focus '
        'ring on it; a click selects without one', (tester) async {
      await start(tester, desktop);
      bool ringed(String title) => find
          .descendant(
            of: find.ancestor(
              of: inChart(title),
              matching: find.byType(ChartDeskRow),
            ),
            matching: find.byWidgetPredicate(
              (w) => w is FocusRing && w.visible,
            ),
          )
          .evaluate()
          .isNotEmpty;

      for (
        var i = 0;
        i < 20 &&
            FocusManager.instance.primaryFocus?.debugLabel != 'home charts';
        i++
      ) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(ringed('Song demo1'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(ringed('Song demo2'), isTrue);
      expect(ringed('Song demo1'), isFalse);

      await tester.tap(inChart('Song demo3'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(ringed('Song demo3'), isFalse);
    });

    testMac('the keyboard opens the selected row menu: Shift+F10, or Tab to '
        'its more button and Enter', (tester) async {
      await start(tester, desktop);
      await tester.tap(inChart('Song demo1'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(find.text('加入佇列'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('加入佇列'), findsNothing);

      // 選取的列露出 ⋮，Tab 走得到；Enter 打開選單，不是播放選取的那首。
      bool onMore() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<PlainIconButton>()
              ?.tooltip ==
          '更多';
      for (var i = 0; i < 20 && !onMore(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(onMore(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('加入佇列'), findsOneWidget);
      expect(queue.calls, isEmpty);
    });

    testMac('hovering a row turns the rank into a play button and shows '
        'more', (tester) async {
      await start(tester, desktop);
      expect(find.byTooltip('更多'), findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(inChart('Song demo1')));
      await tester.pump();

      expect(find.byTooltip('播放'), findsOneWidget);
      expect(find.byTooltip('更多'), findsOneWidget);
      // 滑鼠目標至少 28（DESIGN.md〈無障礙〉）。
      final play = tester.getSize(
        find
            .descendant(
              of: find.byTooltip('播放'),
              matching: find.byType(SizedBox),
            )
            .first,
      );
      expect(play.shortestSide, greaterThanOrEqualTo(28));
    });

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
      expect(tester.getSize(inChart(long.title)).height, 34);
      for (final row in find.byType(ChartDeskRow).evaluate()) {
        expect(row.size!.height, 62);
      }
    });

    testMac('the covers start at the page edge, scroll under the side bar and '
        'play when clicked', (tester) async {
      await start(tester, desktop);
      final side = tester.getRect(find.byType(SideBar));
      final shelf = find.byKey(const Key('cover-shelf'));
      final first = find.descendant(
        of: shelf,
        matching: find.text('Song demo1'),
      );
      expect(tester.getTopLeft(first).dx, side.right + 24);

      await tester.drag(shelf, const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(first).dx, lessThan(side.right));

      await tester.tap(
        find.descendant(of: shelf, matching: find.text('Song demo4')),
      );
      await tester.pump();
      expect(queue.calls, ['temporary demo4']);
    });
  });

  testMac('a narrow window shows one chart as 1–5 and 6–10 side by side', (
    tester,
  ) async {
    await start(tester, window);

    final first = tester.getTopLeft(rowTitled('Song demo1'));
    final sixth = tester.getTopLeft(rowTitled('Song demo6'));
    expect(sixth.dy, first.dy);
    expect(sixth.dx, greaterThan(first.dx));
  });

  /// 鍵盤走封面區：Tab 依序走完 10 張再離開首頁，Shift+Tab 反過來；拿到
  /// 焦點的那張連外框整張看得到，不在側欄或細欄底下，也沒被頂列、播放列或
  /// 右側面板蓋住。
  group('keyboard through the covers', () {
    final shelf = find.byKey(const Key('cover-shelf'));
    final ring = find.descendant(
      of: shelf,
      matching: find.byWidgetPredicate((w) => w is FocusRing && w.visible),
    );
    final all = [for (var i = 1; i <= 10; i++) 'Song demo$i'];

    bool inHome() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<HomePage>() !=
        null;

    /// 焦點停在哪一張封面；不在封面上是 null。
    String? focusedCover(WidgetTester tester) => ring.evaluate().isEmpty
        ? null
        : tester
              .widget<Text>(
                find.descendant(of: ring, matching: find.byType(Text)).first,
              )
              .data;

    Future<void> tab(WidgetTester tester, {bool back = false}) async {
      if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    /// 首頁裡沒被側欄或細欄、頂列、播放列、右側面板蓋住的那一塊。
    Rect sightOf(WidgetTester tester, Size size) => Rect.fromLTRB(
      tester
          .getRect(
            size.width < 1200 ? find.byType(NavRail) : find.byType(SideBar),
          )
          .right,
      58,
      tester.getRect(find.byType(HomePage)).right,
      tester.getRect(find.byType(TransportBar)).top,
    );

    void expectInSight(WidgetTester tester, String title, Size size) {
      final card = tester
          .getRect(ring)
          .inflate(FocusRing.offset + FocusRing.width);
      final shown = sightOf(tester, size);
      expect(
        shown.expandToInclude(card),
        shown,
        reason: '$title at $card is not inside $shown',
      );
      // 捲動區也沒有把外框裁掉。
      final clip = tester.getRect(shelf);
      expect(card.top, greaterThanOrEqualTo(clip.top));
      expect(card.bottom, lessThanOrEqualTo(clip.bottom));
    }

    const sizes = [
      // 視窗能縮到的最小。
      (Size(720, 560), false),
      (Size(800, 600), false),
      (window, false),
      (Size(1200, 800), true),
      (Size(1200, 800), false),
      (desktop, true),
      (desktop, false),
      (Size(1440, 900), true),
      (Size(1440, 900), false),
    ];
    String sizeName(Size size, bool panel) =>
        '${size.width.toInt()} x ${size.height.toInt()}'
        '${size.width < 1200
            ? ''
            : panel
            ? ' with the panel'
            : ' without the panel'}';

    /// 有榜、有佇列、播放列開著；寬級時右側面板照 [panel]。
    Future<void> startPlaying(
      WidgetTester tester,
      Size size, {
      bool panel = true,
    }) async {
      await start(
        tester,
        size,
        initialQueue: Queue.empty
            .add([track('q1'), track('q2'), track('q3')])
            .jumpTo(0),
        playback: PlaybackState(
          track: track('q1'),
          status: PlaybackStatus.paused,
          position: Duration.zero,
          duration: const Duration(minutes: 4),
        ),
      );
      if (size.width >= 1200 && !panel) {
        await tester.tap(find.byTooltip('收起面板'));
        await _settle(tester);
      }
    }

    for (final (size, panel) in sizes) {
      testMac('${sizeName(size, panel)}: Tab walks all ten and leaves the '
          'page, Shift+Tab walks them back', (tester) async {
        await startPlaying(tester, size, panel: panel);

        for (var i = 0; i < 40 && focusedCover(tester) == null; i++) {
          await tab(tester);
        }
        final forward = <String?>[];
        while (inHome() && forward.length < 12) {
          forward.add(focusedCover(tester));
          if (forward.last case final title?) {
            expectInSight(tester, title, size);
          }
          await tab(tester);
        }
        expect(forward, all);

        await tab(tester, back: true);
        final backward = <String?>[];
        while (focusedCover(tester) != null && backward.length < 12) {
          backward.add(focusedCover(tester));
          expectInSight(tester, backward.last!, size);
          await tab(tester, back: true);
        }
        expect(backward, all.reversed);
        for (var i = 0; i < 12 && inHome(); i++) {
          await tab(tester, back: true);
          expect(focusedCover(tester), isNull);
        }
        expect(inHome(), isFalse);
      });
    }

    /// 首頁直捲與封面區橫捲的位置。
    (double, double) scrolled(WidgetTester tester) => (
      Scrollable.of(tester.element(shelf)).position.pixels,
      tester
          .state<ScrollableState>(
            find.descendant(of: shelf, matching: find.byType(Scrollable)),
          )
          .position
          .pixels,
    );

    Future<void> wheel(WidgetTester tester, Offset delta) => wheelAt(
      tester,
      tester
          .getRect(shelf)
          .intersect(Offset.zero & tester.view.physicalSize)
          .center,
      delta,
    );

    Future<void> closeMenu(WidgetTester tester) => openAndCloseMenu(
      tester,
      find.descendant(of: shelf, matching: find.byType(Cover)).at(2),
    );

    for (final (name, leave) in [
      ('switching apps', switchApps),
      ('closing a menu', closeMenu),
    ]) {
      testMac('$name gives the focus back to a cover without scrolling '
          'to it', (tester) async {
        await startPlaying(tester, desktop);
        while (focusedCover(tester) == null) {
          await tab(tester);
        }
        expect(focusedCover(tester), 'Song demo1');

        await wheel(tester, const Offset(200, 0));
        final across = scrolled(tester);
        expect(across.$2, 200);
        await leave(tester);
        expect(focusedCover(tester), 'Song demo1');
        expect(scrolled(tester), across);

        await wheel(tester, const Offset(0, -900));
        final top = scrolled(tester);
        expect(top.$1, 0);
        await leave(tester);
        expect(scrolled(tester), top);

        // 焦點還在那張上，再按 Tab 照樣從它往下走、捲到看得到。
        await tab(tester);
        expect(focusedCover(tester), 'Song demo2');
        expectInSight(tester, 'Song demo2', desktop);
      });
    }

    for (final MapEntry(key: name, value: body) in menuKeyCases.entries) {
      testMac('row keys: $name', (tester) async {
        await startPlaying(tester, const Size(800, 600));
        await tab(tester);
        await body(
          tester,
          TablePage(
            row: (number) => find.byKey(
              ValueKey((
                'chart',
                number - 1,
                TrackRef(pluginId: 'demo', trackId: 'demo$number'),
              )),
            ),
            menuItem: '加入佇列',
            shrink: () => charts.show(
              ChartsState(
                sources: [
                  ready('demo', tracks: [track('demo9')]),
                ],
              ),
            ),
          ),
        );
      });
    }

    testMac('the arrow keys move between the covers and keep them in sight', (
      tester,
    ) async {
      const size = Size(800, 600);
      await startPlaying(tester, size);
      while (focusedCover(tester) == null) {
        await tab(tester);
      }
      for (final (key, title) in [
        (LogicalKeyboardKey.arrowDown, 'Song demo6'),
        (LogicalKeyboardKey.arrowUp, 'Song demo1'),
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(focusedCover(tester), title);
        expectInSight(tester, title, size);
      }
    });

    /// 畫面上唯一的焦點外框圍著什麼；沒有外框或被蓋住時測試失敗。搜尋欄不畫
    /// 外框，用游標表示。
    String stop(WidgetTester tester, Size size) {
      final shown = find.byWidgetPredicate((w) => w is FocusRing && w.visible);
      final focused = FocusManager.instance.primaryFocus!.context!;
      if (focused.findAncestorWidgetOfExactType<EditableText>() != null) {
        expect(shown, findsNothing);
        return 'search field';
      }
      expect(shown, findsOneWidget);
      if (inHome()) {
        final sight = sightOf(tester, size);
        final ring = tester
            .getRect(shown)
            .inflate(FocusRing.offset + FocusRing.width);
        expect(
          sight.expandToInclude(ring),
          sight,
          reason: 'the ring at $ring is not inside $sight',
        );
      }
      final texts = find.descendant(of: shown, matching: find.byType(Text));
      if (texts.evaluate().isNotEmpty) {
        return tester.widgetList<Text>(texts).map((t) => t.data).join(' ');
      }
      final tooltip = find.ancestor(of: shown, matching: find.byType(Tooltip));
      return tester.widget<Tooltip>(tooltip.first).message!;
    }

    for (final (name, leave) in [
      ('switching apps', switchApps),
      ('closing a menu', closeMenu),
    ]) {
      testMac('$name gives the focus back to the chart without scrolling to '
          'the selected row', (tester) async {
        await startPlaying(tester, desktop);
        await tab(tester);
        expect(stop(tester, desktop), startsWith('1 Song demo1 '));

        await wheel(tester, const Offset(0, 900));
        final bottom = scrolled(tester);
        expect(bottom.$1, greaterThan(200));
        await leave(tester);
        expect(scrolled(tester), bottom);

        // 焦點還在榜上：下一次按方向鍵才把選取的列捲出來。
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(stop(tester, desktop), startsWith('2 Song demo2 '));

        // 再捲開，Tab 走到下一站、Shift+Tab 走回榜，也都捲出來。
        await wheel(tester, const Offset(0, 900));
        await leave(tester);
        await tab(tester);
        stop(tester, desktop);
        await wheel(tester, const Offset(0, 900));
        await tab(tester, back: true);
        expect(stop(tester, desktop), startsWith('2 Song demo2 '));
      });
    }

    for (final (size, panel) in sizes) {
      testMac('${sizeName(size, panel)}: Tab goes round twice in the same '
          'order with the focus in sight at every stop', (tester) async {
        await startPlaying(tester, size, panel: panel);

        Future<List<String>> lap() async {
          final names = <String>[];
          for (var i = 0; i < 40; i++) {
            await tab(tester);
            names.add(stop(tester, size));
            if (names.last.startsWith('循環')) break;
          }
          return names;
        }

        final first = await lap();
        expect(first.first, startsWith('1 Song demo1 '));
        final covers = first.indexWhere((n) => n.startsWith('Song demo1 '));
        expect(first.sublist(1, covers), [
          if (size.width < 1200) 'Demo',
          '更多',
          if (size.width < 1200 || !panel) '佇列',
        ]);
        expect([
          for (final n in first.skip(covers).take(10))
            n.split(' ').take(2).join(' '),
        ], all);
        expect(await lap(), first);
      });
    }

    for (final size in const [Size(800, 600), desktop]) {
      testMac('${sizeName(size, true)}: ↓ and ↑ walk the chart and keep the '
          'selected row in sight', (tester) async {
        await startPlaying(tester, size);
        await tab(tester);
        final down = [stop(tester, size)];
        for (var i = 0; i < 9; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          down.add(stop(tester, size));
        }
        expect(down.toSet(), hasLength(10));
        final up = <String>[];
        for (var i = 0; i < 10; i++) {
          up.add(stop(tester, size));
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pumpAndSettle();
        }
        expect(up, down.reversed);
      });
    }

    testMac('dragging the covers under the rail with the mouse leaves them '
        'there', (tester) async {
      await start(tester, const Size(800, 600));
      final rail = tester.getRect(find.byType(NavRail));
      await tester.scrollUntilVisible(
        shelf,
        200,
        scrollable: find
            .descendant(
              of: find.byType(HomePage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.drag(shelf, const Offset(-150, 0));
      await tester.pumpAndSettle();
      final first = find.descendant(
        of: shelf,
        matching: find.text('Song demo1'),
      );
      final left = tester.getTopLeft(first).dx;
      expect(left, lessThan(rail.right));

      final second = find.descendant(
        of: shelf,
        matching: find.text('Song demo2'),
      );
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(first).dx, left);
    });
  });

  testMac(
    'growing the window until the page scrolls back leaves only the large '
    'title',
    (tester) async {
      await start(tester, const Size(1280, 560));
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

      tester.view.physicalSize = Size(1280, 560 + page.maxScrollExtent - 20);
      await _settle(tester);
      expect(page.pixels, 20);
      expect(small, findsNWidgets(2));
      expect(opacityAbove(tester, small.last), 0);
    },
  );

  testMac('a narrow window has the covers too: they start at the page edge and '
      'scroll under the rail', (tester) async {
    await start(tester, window);
    final rail = tester.getRect(find.byType(NavRail));
    final shelf = find.byKey(const Key('cover-shelf'));
    await tester.scrollUntilVisible(
      shelf,
      200,
      scrollable: find
          .descendant(
            of: find.byType(HomePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    final first = find.descendant(of: shelf, matching: find.text('Song demo1'));
    expect(tester.getTopLeft(first).dx, rail.right + 24);
    // 同一首只有一張：側欄底下不鋪倒影。
    expect(
      find.descendant(of: shelf, matching: find.byType(Cover)),
      findsNWidgets(10),
    );

    await tester.drag(shelf, const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first).dx, lessThan(rail.right));
  });

  for (final (name, size) in [
    ('phone', phone),
    ('tablet', tablet),
    ('landscape tablet', const Size(1366, 1024)),
  ]) {
    testWidgets('a $name has no cover shelf', (tester) async {
      await start(tester, size);
      expect(find.byKey(const Key('cover-shelf')), findsNothing);
    });
  }

  testWidgets('a tablet shows one chart in two columns without durations', (
    tester,
  ) async {
    await start(tester, tablet);

    final first = tester.getTopLeft(rowTitled('Song demo1'));
    final sixth = tester.getTopLeft(rowTitled('Song demo6'));
    expect(sixth.dy, first.dy);
    expect(find.text('3:52'), findsNothing);
  });

  /// 同一個音源的榜從骨架換成內容時 out 280 交叉淡出，減少動態效果時照樣
  /// （`DESIGN.md`〈狀態變化對照〉的內容替換）。
  group('skeleton to chart', () {
    SourceChart loading(String id) => SourceChart(manifest: manifestOf(id));

    Future<void> expectCrossFade(WidgetTester tester) async {
      charts.show(ChartsState(sources: [ready('demo')]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(
        opacityAbove(tester, find.byType(ChartSkeletonRow).first),
        inExclusiveRange(0, 1),
      );
      expect(
        opacityAbove(tester, find.text('Song demo1')),
        inExclusiveRange(0, 1),
      );
      await _settle(tester);
      expect(find.byType(ChartSkeletonRow), findsNothing);
      expect(opacityAbove(tester, find.text('Song demo1')), 1);
    }

    for (final reduced in [false, true]) {
      final suffix = reduced ? ' (reduced motion)' : '';
      testWidgets('phone: the loading source cross-fades into its chart'
          '$suffix', (tester) async {
        await start(
          tester,
          phone,
          sources: [loading('demo')],
          reduceMotion: reduced,
        );
        await expectCrossFade(tester);
      });

      testMac('wide: one loading source cross-fades into its two columns, '
          'the column head staying put$suffix', (tester) async {
        await start(
          tester,
          desktop,
          sources: [loading('demo')],
          reduceMotion: reduced,
        );
        await expectCrossFade(tester);
      });

      testMac('wide: plugins still loading cross-fade into the one source '
          '$suffix', (tester) async {
        await start(tester, desktop, starting: true, reduceMotion: reduced);
        await expectCrossFade(tester);
      });
    }
  });

  group('accessibility', () {
    testMac('a source chip draws the focus ring when reached by keyboard', (
      tester,
    ) async {
      await start(tester, window, sources: [ready('demo'), ready('other')]);
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );

      for (var i = 0; i < 40; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final ring = find.ancestor(
          of: find.text('Other'),
          matching: find.byType(FocusRing),
        );
        if (ring.evaluate().isNotEmpty &&
            tester.widget<FocusRing>(ring.first).visible) {
          return;
        }
      }
      fail('Tab never reached the Other chip');
    });

    // 語意樹在版面換掉的那一幀更新；框架的斷言會讓測試失敗。
    testMac('resizing across the width classes with a row selected keeps the '
        'semantics intact and the menu key working', (tester) async {
      final semantics = tester.ensureSemantics();
      await start(tester, desktop);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await _settle(tester);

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

    testWidgets('on a phone the chips and the retry button take 44 tall '
        'taps', (tester) async {
      await start(
        tester,
        phone,
        sources: [
          SourceChart(manifest: manifestOf('demo'), error: const RateLimited()),
          ready('other'),
        ],
      );

      Finder tappable(String text) => find
          .ancestor(of: find.text(text), matching: find.byType(GestureDetector))
          .first;
      expect(tester.getSize(tappable('Demo')).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(tappable('重試')).height, greaterThanOrEqualTo(44));
    });

    testWidgets('with reduced motion expanding fades instead of growing', (
      tester,
    ) async {
      await start(tester, phone, reduceMotion: true);

      await tester.tap(find.text('顯示第 6–10 名'));
      await tester.pump();

      expect(find.byType(AnimatedSize), findsNothing);
      expect(
        find.ancestor(
          of: find.text('Song demo6'),
          matching: find.byType(FadeTransition),
        ),
        findsWidgets,
      );
    });

    testWidgets('without reduced motion expanding grows in place', (
      tester,
    ) async {
      await start(tester, phone);
      expect(find.byType(AnimatedSize), findsOneWidget);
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
}

class _FixedPlayback extends Playback {
  _FixedPlayback(this._state);

  final PlaybackState _state;

  @override
  PlaybackState? build() => _state;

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
