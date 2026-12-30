import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/charts/charts_upkeep.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';

import '../support/fake_http.dart';
import '../support/fjs.dart';

/// 音源說太頻繁、要求驗證或整個擋掉時，它的榜與歌單一起停 30 分鐘不自動請求，使用者
/// 按重試不受限。插件跑在真的引擎裡，網路與時鐘是假的。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory logDir;
  late Log log;
  late DateTime now;
  late List<String> asked;

  /// 路徑對錯誤代碼；沒有就回得好好的。
  late Map<String, String> fail;

  /// 有的話，那個請求等它完成才回來。
  late Map<String, Completer<void>> hold;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_charts_pause_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    now = DateTime(2026, 12, 31, 9);
    asked = [];
    fail = {};
    hold = {};
  });
  tearDown(() async {
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  PluginBundle plugin(String id) => PluginBundle(
    manifest: jsonEncode({
      'id': id,
      'name': id,
      'version': '1.0.0',
      'capabilities': ['charts', 'recommendedPlaylists'],
      'charts': [
        for (final chart in ['top', 'new'])
          {
            'id': chart,
            'title': {'en': chart},
          },
      ],
      'domains': ['api.example.com'],
    }),
    code:
        '''
      async function get(path) {
        const res = await host.http.request({ url: 'https://api.example.com/$id/' + path });
        const body = JSON.parse(res.body);
        if (body.fail) throw new PluginError(body.fail);
      }
      export async function charts({ chartId }) {
        await get(chartId);
        return { tracks: [{ id: chartId, title: chartId, author: '' }] };
      }
      export async function recommendedPlaylists() {
        await get('lists');
        return { playlists: [{ id: 'p', title: 'P' }] };
      }
    ''',
  );

  ProviderContainer open(List<String> ids) {
    final host = PluginHost(
      bundles: [for (final id in ids) plugin(id)],
      log: log,
      httpAdapter: FakeHttp((request) async {
        final path = request.uri.pathSegments.join('/');
        asked.add(path);
        await hold[path]?.future;
        return FakeResponse.json({'fail': ?fail[path]});
      }),
    );
    addTearDown(host.close);
    final c = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => host),
        chartsClockProvider.overrideWithValue(() => now),
        remotePlaylistsClockProvider.overrideWithValue(() => now),
        networkCheckProvider.overrideWithValue(_Online()),
        chartsRetryEveryProvider.overrideWithValue(
          const Duration(milliseconds: 10),
        ),
      ],
      retry: (_, _) => null,
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> showCharts(ProviderContainer c) async {
    c.listen(chartsProvider, (_, _) {});
    await c.read(chartsProvider.notifier).refreshStale();
  }

  Future<void> showLists(ProviderContainer c) async {
    c.listen(recommendationsProvider, (_, _) {});
    await c.read(recommendationsProvider.notifier).refreshStale();
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue);
  }

  AppError? errorOf(ProviderContainer c, ChartRef ref) =>
      c.read(chartsProvider).find(ref)!.error;
  const top = (pluginId: 'one', chartId: 'top');
  const fresh = (pluginId: 'one', chartId: 'new');

  for (final (code, type) in [
    ('rate_limited', isA<RateLimited>()),
    ('verification_required', isA<VerificationRequired>()),
    ('source_blocked', isA<SourceBlocked>()),
  ]) {
    test('$code: opening home asks for none of its charts for half an hour, '
        'and other sources go on', () async {
      fail['one/top'] = code;
      final c = open(['one', 'two']);
      await showCharts(c);
      expect(errorOf(c, top), type);
      expect(asked, hasLength(4));

      // 不到一小時，只剩沒抓到的那張該重抓。
      asked.clear();
      now = now.add(const Duration(minutes: 29));
      await showCharts(c);
      expect(asked, isEmpty);
      expect(errorOf(c, top), isA<RateLimited>());

      fail.clear();
      now = now.add(const Duration(minutes: 2));
      await showCharts(c);
      expect(asked, ['one/top']);
      expect(errorOf(c, top), isNull);
    });
  }

  test('the user can always ask again, and an answer ends the pause', () async {
    fail['one/top'] = 'rate_limited';
    final c = open(['one']);
    await showCharts(c);
    asked.clear();
    final charts = c.read(chartsProvider.notifier);

    await charts.refresh(only: top);
    expect(asked, ['one/top']);

    fail.clear();
    await charts.refresh(only: fresh);
    asked.clear();
    await showCharts(c);
    expect(asked, ['one/top']);
  });

  test('a limited chart pauses the playlists of its source, and the other '
      'way round', () async {
    fail['one/top'] = 'rate_limited';
    fail['two/lists'] = 'rate_limited';
    final c = open(['one', 'two']);
    await showCharts(c);
    asked.clear();
    await showLists(c);
    expect(asked, ['two/lists']);

    asked.clear();
    now = now.add(const Duration(minutes: 20));
    fail.clear();
    // 沒有資料庫：重來一次就是一張榜都沒有，兩個音源都該抓。
    c.invalidate(chartsProvider);
    await showCharts(c);
    expect(asked, isEmpty);
  });

  test('another chart answering late does not end a pause that began '
      'meanwhile', () async {
    final c = open(['one']);
    await showCharts(c);
    fail['one/top'] = 'rate_limited';
    hold['one/new'] = Completer();
    final both = c.read(chartsProvider.notifier).refresh();
    await until(() => errorOf(c, top) != null);
    hold['one/new']!.complete();
    await both;

    asked.clear();
    now = now.add(const Duration(minutes: 29));
    await showLists(c);
    expect(asked, isEmpty);
  });

  test('looking for the network and coming back to the app leave it alone '
      'too', () async {
    fail['one/top'] = 'rate_limited';
    fail['two/top'] = 'network';
    final c = open(['one', 'two']);
    await showCharts(c);
    asked.clear();
    c.listen(chartsUpkeepProvider, (_, _) {});
    // 每隔一下看一次：網路在，向連不上的那個再要。
    await until(() => asked.length >= 2);
    expect(asked.toSet(), {'two/top'});

    asked.clear();
    final binding = TestWidgetsFlutterBinding.instance;
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(binding.handleAppLifecycleStateChanged);
    await until(() => asked.isNotEmpty);
    expect(asked.toSet(), {'two/top'});
  });
}

class _Online extends NetworkCheck {
  @override
  Future<bool> reaches(String host) async => true;
}
