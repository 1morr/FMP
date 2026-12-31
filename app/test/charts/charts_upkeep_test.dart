import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/charts/charts_upkeep.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:go_router/go_router.dart';

/// 網路恢復或切回 App 時榜自己重抓（ISSUES 第 54 條），看不到榜時不看網路。抓榜本身
/// 在 `charts_test.dart`；這裡的榜只記被叫了幾次。
void main() {
  late _Charts charts;
  late _Network network;

  setUp(() {
    charts = _Charts();
    network = _Network();
  });

  Future<ProviderContainer> open(WidgetTester tester) async {
    final c = ProviderContainer(
      overrides: [
        chartsProvider.overrideWith(() => charts),
        networkCheckProvider.overrideWithValue(network),
      ],
    );
    addTearDown(c.dispose);
    c.listen(chartsUpkeepProvider, (_, _) {});
    await tester.pump();
    // 打開時先重抓一次過期的。
    expect(charts.refreshes, 1);
    charts.refreshes = 0;
    return c;
  }

  void go(WidgetTester tester, List<AppLifecycleState> states) =>
      states.forEach(tester.binding.handleAppLifecycleStateChanged);
  const away = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ];
  const back = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];

  /// 一秒一秒走 [seconds] 秒，這段時間看了幾次網路。
  Future<int> checksIn(WidgetTester tester, int seconds) async {
    final before = network.asked.length;
    for (var i = 0; i < seconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    return network.asked.length - before;
  }

  testWidgets('looks at the network every 5 seconds only while a chart is '
      'missing for it, and fetches once it is back', (tester) async {
    await open(tester);
    await tester.pump(const Duration(minutes: 1));
    expect(network.asked, isEmpty);

    charts.show({'one': const NetworkError()});
    await tester.pump(const Duration(seconds: 11));
    expect(network.asked, ['one.example.com', 'one.example.com']);
    expect(charts.refreshes, 0);

    network.up = {'one'};
    await tester.pump(const Duration(seconds: 5));
    expect(charts.refreshes, 1);

    charts.show({'one': null});
    await tester.pump(const Duration(minutes: 10));
    expect(network.asked, hasLength(3));
    expect(charts.refreshes, 1);
  });

  testWidgets('with no network at all it keeps looking every 5 seconds, also '
      'when only one chart has noticed', (tester) async {
    final c = await open(tester);
    charts.show({'one': const NetworkError(), 'two': null});
    // 每次都看兩個主機：出事的，和好的那個。
    expect(await checksIn(tester, 60), 24);
    charts.show({'one': const NetworkError(), 'two': const NetworkError()});
    expect(await checksIn(tester, 60), 24);
    c.dispose();
  });

  testWidgets('a source that is down while the network is up is asked less '
      'and less often', (tester) async {
    final c = await open(tester);
    network.up = {'one'};
    charts.show({'one': const NetworkError()});
    // 5、10、20、40、80、160、320 秒之後，再來每 10 分鐘一次。
    await tester.pump(const Duration(seconds: 636));
    expect(charts.refreshes, 7);
    await tester.pump(const Duration(minutes: 20));
    expect(charts.refreshes, 9);
    c.dispose();
  });

  testWidgets('one source that cannot be reached while another can is looked '
      'at less and less often; the user asking starts over', (tester) async {
    final c = await open(tester);
    network.up = {'two'};
    charts.show({'one': const NetworkError(), 'two': null});
    int looks() => network.asked.where((h) => h.startsWith('one')).length;
    await tester.pump(const Duration(seconds: 636));
    expect(looks(), 7);
    await tester.pump(const Duration(minutes: 20));
    expect(looks(), 9);
    expect(charts.refreshes, 0);

    await c.read(chartsProvider.notifier).refresh();
    await tester.pump(const Duration(seconds: 16));
    expect(looks(), 11);

    // 切回 App 也是。
    await tester.pump(const Duration(minutes: 10));
    final before = looks();
    go(tester, [...away, ...back]);
    await tester.pump(const Duration(seconds: 16));
    expect(looks(), before + 2);
    c.dispose();
  });

  testWidgets('coming back to the app asks again at once; out of sight it '
      'does not look', (tester) async {
    final c = await open(tester);
    charts.show({'one': const NetworkError()});

    go(tester, away);
    expect(await checksIn(tester, 300), 0);

    go(tester, back);
    expect(charts.refreshes, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(network.asked, hasLength(1));
    c.dispose();
  });

  testWidgets('hidden while a check is under way, it stops there', (
    tester,
  ) async {
    final c = await open(tester);
    network.takes = const Duration(seconds: 3);
    network.up = {'one'};
    charts.show({'one': const NetworkError()});
    expect(await checksIn(tester, 6), 1);

    go(tester, away);
    expect(await checksIn(tester, 600), 0);
    expect(charts.refreshes, 0);

    go(tester, back);
    expect(charts.refreshes, 1);
    expect(await checksIn(tester, 6), 1);
    c.dispose();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a chart that fails while the app is hidden waits until it is '
      'back', (tester) async {
    final c = await open(tester);
    go(tester, away);
    charts.show({'one': const NetworkError()});
    expect(await checksIn(tester, 600), 0);

    go(tester, back);
    expect(charts.refreshes, 1);
    expect(await checksIn(tester, 6), 1);
    c.dispose();
  });

  testWidgets('opened while the app is hidden it waits too', (tester) async {
    go(tester, away);
    charts.initial = {'one': const NetworkError()};
    final c = ProviderContainer(
      overrides: [
        chartsProvider.overrideWith(() => charts),
        networkCheckProvider.overrideWithValue(network),
      ],
    );
    c.listen(chartsUpkeepProvider, (_, _) {});
    expect(await checksIn(tester, 60), 0);
    expect(charts.refreshes, 0);

    go(tester, back);
    expect(charts.refreshes, 1);
    expect(await checksIn(tester, 6), 1);
    c.dispose();
  });

  group('in the app', () {
    Future<void> start(WidgetTester tester) async {
      charts.initial = {'one': const NetworkError(), 'two': null};
      await tester.pumpWidget(
        buildRoot(
          overrides: [
            chartsProvider.overrideWith(() => charts),
            networkCheckProvider.overrideWithValue(network),
            // 沒有歌時播放頁會自己關掉。
            playbackProvider.overrideWith(_Paused.new),
          ],
        ),
      );
      await checksIn(tester, 2);
      expect(charts.refreshes, 1);
      charts.refreshes = 0;
      network.asked.clear();
    }

    GoRouter router(WidgetTester tester) =>
        GoRouter.of(tester.element(find.byType(HomePage, skipOffstage: false)));

    for (final (what, path) in [
      ('another page', recommendedPath),
      ('the player', '/player'),
    ]) {
      testWidgets('home under $what does not look; back on it, it does at '
          'once', (tester) async {
        await start(tester);
        expect(await checksIn(tester, 10), greaterThan(0));

        router(tester).push(path);
        // 換頁的動畫還看得到首頁。
        await checksIn(tester, 2);
        expect(find.byType(HomePage, skipOffstage: false), findsOneWidget);
        expect(find.byType(HomePage), findsNothing);
        expect(await checksIn(tester, 60), 0);
        // 這時切出去再回來也不關它的事。
        go(tester, [...away, ...back]);
        expect(await checksIn(tester, 60), 0);
        expect(charts.refreshes, 0);

        router(tester).pop();
        await checksIn(tester, 2);
        expect(charts.refreshes, 1);
        expect(await checksIn(tester, 6), greaterThan(0));
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('a whole chart looks for home; under the player nobody does', (
      tester,
    ) async {
      await start(tester);
      final context = tester.element(find.byType(HomePage));
      openChart(context, (pluginId: 'two', chartId: 'top'));
      await checksIn(tester, 2);
      expect(await checksIn(tester, 10), greaterThan(0));

      router(tester).push('/player');
      await checksIn(tester, 2);
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(await checksIn(tester, 60), 0);

      charts.refreshes = 0;
      router(tester).pop();
      await checksIn(tester, 2);
      expect(charts.refreshes, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('nowhere near a chart nothing looks', (tester) async {
      await start(tester);
      router(tester).go('/search');
      await checksIn(tester, 2);
      expect(await checksIn(tester, 60), 0);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

class _Charts extends Charts {
  static PluginManifest _manifest(String id) => PluginManifest.parse('''{
    "id": "$id", "name": "$id", "version": "1.0.0", "capabilities": ["charts"],
    "domains": ["*.example.com", "$id.example.com"],
    "charts": [{"id": "top", "title": {"en": "Top"}}]
  }''');

  int refreshes = 0;
  Map<String, AppError?> initial = const {};

  @override
  ChartsState build() => _of(initial);

  void show(Map<String, AppError?> errors) => state = _of(errors);

  static ChartsState _of(Map<String, AppError?> errors) => ChartsState(
    charts: [
      for (final MapEntry(key: id, value: error) in errors.entries)
        SourceChart(
          manifest: _manifest(id),
          declaration: _manifest(id).charts.single,
          error: error,
          chart: Chart(
            fetchedAt: DateTime.now(),
            tracks: [
              Track(
                ref: TrackRef(pluginId: id, trackId: '1'),
                title: id,
                author: '',
              ),
            ],
          ),
        ),
    ],
  );

  @override
  Future<void> refreshStale() async => refreshes++;

  @override
  Future<void> refresh({ChartRef? only, Set<String>? sources}) async =>
      ref.read(chartsAskedProvider.notifier).add();
}

class _Paused extends Playback {
  @override
  PlaybackState? build() => const PlaybackState(
    track: Track(
      ref: TrackRef(pluginId: 'one', trackId: '1'),
      title: 'one',
      author: '',
    ),
    status: PlaybackStatus.paused,
  );

  @override
  void preloadNext(Track? track) {}
}

class _Network extends NetworkCheck {
  /// 連得到的音源。
  Set<String> up = {};
  Duration takes = Duration.zero;
  final asked = <String>[];

  @override
  Future<bool> reaches(String host) async {
    asked.add(host);
    if (takes > Duration.zero) await Future<void>.delayed(takes);
    return up.contains(host.split('.').first);
  }
}
