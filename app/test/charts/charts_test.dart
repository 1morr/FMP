import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show RequestOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/plugins/plugins.dart';

import '../drift/app_database/generated/schema_v8.dart' as v8;
import '../support/fake_http.dart';
import '../support/fjs.dart';

/// 排行榜與它的快取（ARCHITECTURE〈快取〉、`docs/design/home.html`）：先顯示
/// 快取、超過 1 小時在背景重抓、下拉強制重抓、失敗時留著上次的榜。插件是寫在
/// 這裡的小插件，跑在真的引擎裡，網路換成 [FakeHttp]；資料庫是記憶體裡的
/// drift，同一個資料庫開新的 container 就是重開 App；時鐘是假的。
void main() {
  late Directory logDir;
  late Log log;
  late AppDatabase database;
  late DateTime now;

  /// 每個音源的回應；預設回一份三首的榜，曲名帶著第幾次抓。
  late Map<String, FakeResponse Function()> respond;
  late Map<String, int> fetches;

  /// 有的話，那個音源的回應等它完成才回來（看抓榜途中的狀態）。
  late Map<String, Completer<void>> hold;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_charts_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    database = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 11, 20, 9);
    fetches = {};
    respond = {};
    hold = {};
  });
  tearDown(() async {
    await database.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  String manifest(
    String id, {
    bool charts = true,
    List<String> ids = const ['top'],
  }) => jsonEncode({
    'id': id,
    'name': id.toUpperCase(),
    'version': '1.0.0',
    'capabilities': [if (charts) 'charts' else 'search'],
    'domains': ['api.example.com'],
    if (charts)
      'charts': [
        for (final chart in ids)
          {
            'id': chart,
            'title': {'en': '$id $chart'},
          },
      ],
  });

  /// 向 `https://api.example.com/<id>` 要榜；503 是連不上，429 是限流。
  String plugin(String id) =>
      '''
    export async function charts({ chartId, limit }) {
      if (limit !== 100) throw new Error('limit ' + limit);
      const path = '$id' + (chartId === 'top' ? '' : '-' + chartId);
      const res = await host.http.request({ url: 'https://api.example.com/' + path });
      if (res.status === 503) throw new PluginError('network', 'offline');
      if (res.status === 451) throw new PluginError('unavailable_region', 'not here');
      if (res.status === 429) throw new PluginError('rate_limited', 'busy');
      return JSON.parse(res.body);
    }
  ''';

  FakeResponse chartOf(String id) {
    final n = fetches[id]!;
    return FakeResponse.json({
      'tracks': [
        for (var i = 1; i <= 3; i++)
          {'id': '$id-$i', 'title': '$id #$i (fetch $n)', 'author': 'A'},
      ],
    });
  }

  Future<FakeResponse> handle(RequestOptions request) async {
    final id = request.uri.pathSegments.single;
    fetches[id] = (fetches[id] ?? 0) + 1;
    await hold[id]?.future;
    return (respond[id] ?? () => chartOf(id))();
  }

  /// 開 App：每次都是新的宿主與 container，資料庫沿用。
  ProviderContainer open(
    List<String> ids, {
    AppDatabase? db,
    bool withDatabase = true,
    List<String> without = const [],
    Map<String, List<String>> charts = const {},
    Map<String, String> saved = const {},
  }) {
    final host = PluginHost(
      bundles: [
        for (final id in ids)
          PluginBundle(
            manifest: manifest(id, ids: charts[id] ?? const ['top']),
            code: plugin(id),
          ),
        for (final id in without)
          PluginBundle(manifest: manifest(id, charts: false), code: ''),
      ],
      log: log,
      httpAdapter: FakeHttp(handle),
    );
    addTearDown(host.close);
    final container = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => host),
        if (withDatabase) appDatabaseProvider.overrideWithValue(db ?? database),
        chartsClockProvider.overrideWithValue(() => now),
        savedSettingsProvider.overrideWithValue(saved),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  /// 讀 [chartsProvider]（首頁打開），等抓榜與存檔都做完。
  Future<ChartsState> show(ProviderContainer c) async {
    c.listen(chartsProvider, (_, _) {});
    await c.read(chartsProvider.notifier).refreshStale();
    return c.read(chartsProvider);
  }

  List<String>? titles(ChartsState state, [int source = 0]) => [
    for (final t in state.charts[source].chart?.tracks ?? const []) t.title,
  ];

  test('the first time fetches the top 100 of every source that declares '
      'charts, in plugin order, and saves them', () async {
    final state = await show(open(['one', 'two'], without: ['plain']));

    expect(state.charts.map((s) => s.manifest.id), ['one', 'two']);
    expect(titles(state, 0), [
      'one #1 (fetch 1)',
      'one #2 (fetch 1)',
      'one #3 (fetch 1)',
    ]);
    expect(state.charts[0].chart!.fetchedAt, now);
    expect(state.charts[1].error, isNull);
    expect(fetches, {'one': 1, 'two': 1});
  });

  test('a source can have several charts: they stay together, in plugin '
      'order, and each is fetched on its own', () async {
    respond['two-new'] = () => const FakeResponse(503);
    final c = open(
      ['two', 'one'],
      charts: {
        'one': ['top'],
        'two': ['top', 'new'],
      },
    );
    final state = await show(c);

    expect(
      [for (final s in state.charts) '${s.ref.pluginId}/${s.ref.chartId}'],
      ['two/top', 'two/new', 'one/top'],
    );
    expect(
      [for (final s in state.interleaved) s.ref.pluginId],
      ['two', 'one', 'two'],
    );
    expect(state.charts[0].chart, isNotNull);
    expect(state.charts[1].error, isA<NetworkError>());
    // 另一個音源好好的：不是沒有網路，是它連不上；只看它的榜時也一樣。
    List<String> down(ChartsState s) => [for (final m in s.unreachable) m.id];
    expect(down(state), ['two']);
    expect(state.offline, isFalse);
    expect(down(state.only('two')), ['two']);
    expect(state.only('two').offline, isFalse);
    expect(state.only('one').charts.single.manifest.id, 'one');
    expect(down(state.only('one')), isEmpty);

    // 只有沒抓到的那張重抓，抓到的還新。
    respond.remove('two-new');
    await c.read(chartsProvider.notifier).refreshStale();
    expect(fetches, {'one': 1, 'two': 1, 'two-new': 2});
    expect(down(c.read(chartsProvider)), isEmpty);

    // 只重抓一個音源的。
    await c.read(chartsProvider.notifier).refresh(sources: {'two'});
    expect(fetches, {'one': 1, 'two': 2, 'two-new': 3});

    // 每個音源都有連不到的才是沒有網路。
    respond['one'] = respond['two'] = () => const FakeResponse(503);
    await c.read(chartsProvider.notifier).refresh();
    expect(c.read(chartsProvider).offline, isTrue);
    expect(c.read(chartsProvider).only('one').offline, isTrue);
  });

  test('a fresh chart whose refresh failed offline is fetched again once '
      'asked', () async {
    final c = open(['one']);
    await show(c);
    respond['one'] = () => const FakeResponse(503);
    await c.read(chartsProvider.notifier).refresh();
    expect(c.read(chartsProvider).offline, isTrue);

    respond.remove('one');
    await c.read(chartsProvider.notifier).refreshStale();
    expect(c.read(chartsProvider).offline, isFalse);
    expect(fetches['one'], 3);
  });

  test(
    'reopening within an hour shows the saved chart without fetching',
    () async {
      await show(open(['one']));
      now = now.add(const Duration(minutes: 59));

      final state = await show(open(['one']));

      expect(titles(state), contains('one #1 (fetch 1)'));
      expect(fetches['one'], 1);
    },
  );

  test('reopening after more than an hour shows the saved chart first, then '
      'fetches it again in the background', () async {
    await show(open(['one']));
    now = now.add(const Duration(minutes: 61));
    final c = open(['one']);
    c.listen(chartsProvider, (_, _) {});

    final refreshed = c.read(chartsProvider.notifier).refreshStale();
    // 抓的途中畫面已經有上次的榜。
    await Future.doWhile(() async {
      await Future<void>.delayed(Duration.zero);
      return c.read(chartsProvider).charts.single.chart == null;
    });
    final during = c.read(chartsProvider).charts.single;
    expect(during.chart!.tracks.first.title, 'one #1 (fetch 1)');
    expect(during.loading, isTrue);

    await refreshed;
    final after = c.read(chartsProvider).charts.single;
    expect(after.chart!.tracks.first.title, 'one #1 (fetch 2)');
    expect(after.chart!.fetchedAt, now);
    expect(after.loading, isFalse);
  });

  test('a chart saved by the version before is fetched again at once; offline '
      'it stays and keeps its time', () async {
    final file = File('${logDir.path}/old.sqlite');
    final fetchedAt = now.subtract(const Duration(minutes: 10));
    final old = v8.DatabaseAtV8(NativeDatabase(file));
    await old.customStatement(
      "INSERT INTO chart_snapshots VALUES ('netease', "
      '${fetchedAt.millisecondsSinceEpoch})',
    );
    for (var i = 0; i < 20; i++) {
      await old.customStatement(
        'INSERT INTO chart_entries (rank, plugin_id, track_id, title, author) '
        "VALUES ($i, 'netease', '$i', 'old $i', 'A')",
      );
    }
    await old.close();
    final db = AppDatabase(NativeDatabase(file));
    addTearDown(db.close);
    ProviderContainer reopen() => open(
      ['netease'],
      db: db,
      charts: {
        'netease': ['hot'],
      },
    );

    respond['netease-hot'] = () => const FakeResponse(503);
    final offline = (await show(reopen())).charts.single;
    expect(fetches['netease-hot'], 1);
    expect(offline.chart!.tracks, hasLength(20));
    expect(offline.chart!.fetchedAt, fetchedAt);
    expect(offline.error, isA<NetworkError>());

    respond.clear();
    final online = (await show(reopen())).charts.single;
    expect(fetches['netease-hot'], 2);
    expect(online.chart!.tracks.first.title, 'netease-hot #1 (fetch 2)');
    expect(online.chart!.fetchedAt, now);

    await show(reopen());
    expect(fetches['netease-hot'], 2);
  });

  test('staying on the home page past the hour fetches again the next time '
      'it shows', () async {
    final c = open(['one']);
    await show(c);
    now = now.add(const Duration(minutes: 30));
    await c.read(chartsProvider.notifier).refreshStale();
    expect(fetches['one'], 1);

    now = now.add(const Duration(minutes: 31));
    await c.read(chartsProvider.notifier).refreshStale();
    expect(fetches['one'], 2);
  });

  test('pulling to refresh fetches every source even when the chart is '
      'fresh', () async {
    final c = open(['one', 'two']);
    await show(c);

    await c.read(chartsProvider.notifier).refresh();

    expect(fetches, {'one': 2, 'two': 2});
    expect(titles(c.read(chartsProvider)), contains('one #1 (fetch 2)'));
  });

  test('offline with a saved chart keeps showing it and says when it was '
      'fetched', () async {
    await show(open(['one']));
    final fetchedAt = now;
    now = now.add(const Duration(hours: 3));
    respond['one'] = () => const FakeResponse(503);

    final source = (await show(open(['one']))).charts.single;

    expect(source.chart!.tracks.first.title, 'one #1 (fetch 1)');
    expect(source.chart!.fetchedAt, fetchedAt);
    expect(source.error, isA<NetworkError>());
    expect(source.loading, isFalse);
  });

  test('a failure without a saved chart has no chart; retrying asks only '
      'that source again', () async {
    respond['busy'] = () => const FakeResponse(429);
    final c = open(['one', 'busy']);
    final state = await show(c);
    expect(state.charts[1].chart, isNull);
    expect(state.charts[1].error, isA<RateLimited>());
    expect(state.offline, isFalse);

    respond.remove('busy');
    await c
        .read(chartsProvider.notifier)
        .refresh(only: (pluginId: 'busy', chartId: 'top'));

    final retried = c.read(chartsProvider).charts[1];
    expect(retried.error, isNull);
    expect(retried.chart!.tracks, hasLength(3));
    expect(fetches, {'one': 1, 'busy': 2});
  });

  test('every chart of a source is saved, and none is mixed up', () async {
    const charts = {
      'two': ['top', 'new'],
    };
    await show(open(['one', 'two'], charts: charts));
    now = now.add(const Duration(minutes: 5));
    final state = await show(open(['one', 'two'], charts: charts));

    expect(fetches['two-new'], 1);
    expect(
      [for (var i = 0; i < 3; i++) titles(state, i)!.first],
      ['one #1 (fetch 1)', 'two #1 (fetch 1)', 'two-new #1 (fetch 1)'],
    );
  });

  group('a chart the source does not offer here', () {
    const charts = {
      'one': ['top', 'new'],
    };
    SourceChart top(ProviderContainer c) =>
        c.read(chartsProvider).find((pluginId: 'one', chartId: 'top'))!;

    test('is dropped with the one saved before, and asked again only after a '
        'while', () async {
      await show(open(['one'], charts: charts));
      now = now.add(const Duration(hours: 2));
      respond['one'] = () => const FakeResponse(451);
      final c = open(['one'], charts: charts);
      final state = await show(c);
      expect(top(c).notHere, isTrue);
      expect(top(c).chart, isNull);
      expect(top(c).loading, isFalse);
      expect(state.unreachable, isEmpty);
      expect(state.todayHot.map((t) => t.title), [
        for (var i = 1; i <= 3; i++) 'one-new #$i (fetch 2)',
      ]);
      expect(fetches, {'one': 2, 'one-new': 2});

      now = now.add(chartNotHereRetryAfter);
      await c.read(chartsProvider.notifier).refreshStale();
      expect(fetches['one'], 2);
      now = now.add(const Duration(minutes: 1));
      await c.read(chartsProvider.notifier).refreshStale();
      expect(fetches['one'], 3);
      expect(top(c).notHere, isTrue);
    });

    test('is known from the start after a restart, asked once, and back when '
        'the source has it', () async {
      respond['one'] = () => const FakeResponse(451);
      await show(open(['one'], charts: charts));

      Future<ProviderContainer> reopen() async {
        final saved = await SettingsStore(database).load();
        final c = open(['one'], charts: charts, saved: saved);
        c.listen(chartsProvider, (_, _) {});
        await c.read(pluginHostProvider.future);
        return c;
      }

      final again = await reopen();
      expect(top(again).notHere, isTrue);
      expect(top(again).chart, isNull);
      await show(again);
      expect(fetches['one'], 2);

      // 再問的時候斷網：照樣不出現，網路回來就再問。
      respond['one'] = () => const FakeResponse(503);
      final offline = await reopen();
      await show(offline);
      expect(top(offline).notHere, isTrue);
      expect(top(offline).error, isA<NetworkError>());

      respond.remove('one');
      await offline.read(chartsProvider.notifier).refreshStale();
      expect(top(offline).notHere, isFalse);
      expect(top(offline).chart!.tracks, hasLength(3));
      expect(top(await reopen()).notHere, isFalse);
    });

    test('stays gone while it is asked again', () async {
      respond['one'] = () => const FakeResponse(451);
      final c = open(['one'], charts: charts);
      await show(c);
      hold['one'] = Completer();
      final asked = c.read(chartsProvider.notifier).refresh();
      await Future<void>.delayed(Duration.zero);
      expect(top(c).loading, isTrue);
      expect(top(c).notHere, isTrue);
      expect(top(c).error, isA<Unavailable>());
      hold['one']!.complete();
      await asked;
    });
  });

  test('retrying a source without a chart clears its failure while it '
      'fetches', () async {
    respond['one'] = () => const FakeResponse(429);
    final c = open(['one']);
    await show(c);
    expect(c.read(chartsProvider).charts.single.error, isA<RateLimited>());

    respond.remove('one');
    hold['one'] = Completer();
    final retry = c
        .read(chartsProvider.notifier)
        .refresh(only: (pluginId: 'one', chartId: 'top'));
    await Future<void>.delayed(Duration.zero);
    final during = c.read(chartsProvider).charts.single;
    expect(during.loading, isTrue);
    expect(during.error, isNull);

    hold['one']!.complete();
    await retry;
    expect(c.read(chartsProvider).charts.single.chart, isNotNull);
  });

  test('asked while the plugins are still loading, it fetches once they '
      'load', () async {
    final loaded = Completer<PluginHost>();
    final c = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => loaded.future),
        appDatabaseProvider.overrideWithValue(database),
        chartsClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    c.listen(chartsProvider, (_, _) {});
    await c.read(chartsProvider.notifier).refreshStale();
    expect(c.read(chartsProvider).starting, isTrue);

    final host = PluginHost(
      bundles: [PluginBundle(manifest: manifest('one'), code: plugin('one'))],
      log: log,
      httpAdapter: FakeHttp(handle),
    );
    addTearDown(host.close);
    loaded.complete(host);
    await Future.doWhile(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return c.read(chartsProvider).charts.firstOrNull?.chart == null;
    }).timeout(const Duration(seconds: 5));

    expect(fetches['one'], 1);
  });

  test('without a database the chart lives only in memory', () async {
    final c = open(['one'], withDatabase: false);
    final state = await show(c);
    expect(state.charts.single.chart!.tracks, hasLength(3));

    await show(open(['one']));
    expect(fetches['one'], 2);
  });
}
