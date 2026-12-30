import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/charts/charts_upkeep.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/plugins/plugins.dart';

/// 網路恢復或切回 App 時榜自己重抓（ISSUES 第 54 條）。抓榜本身在
/// `charts_test.dart`；這裡的榜只記被叫了幾次。
void main() {
  late _Charts charts;
  late _Network network;

  Future<ProviderContainer> open(WidgetTester tester) async {
    charts = _Charts();
    network = _Network();
    final c = ProviderContainer(
      overrides: [
        chartsProvider.overrideWith(() => charts),
        networkCheckProvider.overrideWithValue(network),
      ],
    );
    addTearDown(c.dispose);
    c.listen(chartsUpkeepProvider, (_, _) {});
    return c;
  }

  testWidgets('looks at the network every 5 seconds only while a chart is '
      'missing for it, and fetches once it is back', (tester) async {
    await open(tester);
    await tester.pump(const Duration(minutes: 1));
    expect(network.asked, 0);

    charts.show(const NetworkError());
    await tester.pump(const Duration(seconds: 11));
    expect(network.asked, 2);
    expect(network.host, 'api.example.com');
    expect(charts.refreshes, 0);

    network.up = true;
    await tester.pump(const Duration(seconds: 5));
    expect(charts.refreshes, 1);

    charts.show(null);
    await tester.pump(const Duration(minutes: 10));
    expect(network.asked, 3);
    expect(charts.refreshes, 1);
  });

  testWidgets('a source that is down while the network is up is asked less '
      'and less often', (tester) async {
    final c = await open(tester);
    network.up = true;
    charts.show(const NetworkError());
    // 5、10、20、40、80、160 秒之後，再來每 5 分鐘一次。
    await tester.pump(const Duration(seconds: 316));
    expect(charts.refreshes, 6);
    await tester.pump(const Duration(minutes: 10));
    expect(charts.refreshes, 8);
    c.dispose();
  });

  testWidgets('coming back to the app asks again at once; out of sight it '
      'does not look', (tester) async {
    final c = await open(tester);
    charts.show(const NetworkError());
    void go(List<AppLifecycleState> states) =>
        states.forEach(tester.binding.handleAppLifecycleStateChanged);

    go([AppLifecycleState.inactive, AppLifecycleState.hidden]);
    await tester.pump(const Duration(minutes: 5));
    expect(network.asked, 0);

    go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    expect(charts.refreshes, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(network.asked, 1);
    c.dispose();
  });
}

class _Charts extends Charts {
  static final _manifest = PluginManifest.parse('''{
    "id": "one", "name": "One", "version": "1.0.0",
    "capabilities": ["charts"], "domains": ["*.example.com", "api.example.com"],
    "charts": [{"id": "top", "title": {"en": "Top"}}]
  }''');

  int refreshes = 0;

  @override
  ChartsState build() => const ChartsState();

  void show(AppError? error) => state = ChartsState(
    charts: [
      SourceChart(
        manifest: _manifest,
        declaration: _manifest.charts.single,
        error: error,
      ),
    ],
  );

  @override
  Future<void> refreshStale() async => refreshes++;
}

class _Network extends NetworkCheck {
  bool up = false;
  int asked = 0;
  String? host;

  @override
  Future<bool> reaches(String host) async {
    asked++;
    this.host = host;
    return up;
  }
}
