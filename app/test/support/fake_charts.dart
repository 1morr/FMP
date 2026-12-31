import 'package:fmp/charts/charts.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';

/// 狀態由測試給的排行榜，不抓。
class FakeCharts extends Charts {
  FakeCharts(this._state);

  ChartsState _state;

  void show(ChartsState next) {
    _state = next;
    if (_built) state = next;
  }

  bool _built = false;

  @override
  ChartsState build() {
    _built = true;
    return _state;
  }

  @override
  Future<void> refreshStale() async {}

  @override
  Future<void> refresh({ChartRef? only, Set<String>? sources}) async {}
}

/// [manifest] 的一張榜，不必真的宣告過。
SourceChart chartOf(
  PluginManifest manifest,
  List<Track> tracks, {
  required DateTime at,
  bool loading = false,
  bool notHere = false,
}) => SourceChart(
  manifest: manifest,
  declaration: const ChartDeclaration(id: 'top', titles: {'en': 'Top'}),
  chart: loading || notHere ? null : Chart(tracks: tracks, fetchedAt: at),
  loading: loading,
  notHere: notHere,
);
