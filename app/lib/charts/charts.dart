import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/chart_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart'
    show sourceAccessProvider;

/// 現在幾點；排行榜多舊、該不該重抓看它。測試換成假的時鐘。
final chartsClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// 榜比這個舊就在背景重抓（ARCHITECTURE〈快取〉）；固定值，設定不能調
/// （brief〈之後的里程碑〉的不做清單）。
const chartStaleAfter = Duration(hours: 1);

/// 音源說這個地區不提供的榜，隔這麼久才自動再問；重開 App 也問一次（人可能換了地方）。
const chartNotHereRetryAfter = Duration(hours: 6);

/// 每張榜抓前幾名。首頁只畫前三首，其他的在整張榜。
const chartLength = 100;

/// 一張排行榜：各自抓、各自失敗、各自重試。
class SourceChart {
  const SourceChart({
    required this.manifest,
    required this.declaration,
    this.chart,
    this.loading = false,
    this.error,
    this.notHere = false,
  });

  /// 這張榜的插件；畫面用它的名稱與音源標識。
  final PluginManifest manifest;

  /// 插件宣告的這張榜，有它的 id 與榜名。
  final ChartDeclaration declaration;

  ChartRef get ref => (pluginId: manifest.id, chartId: declaration.id);

  /// 最後一份抓到的榜（這次抓的，或資料庫裡上次的）；從沒抓到過是 null。
  final Chart? chart;

  /// 正在讀快取或抓榜；有 [chart] 時是背景重抓，畫面照常顯示它。
  final bool loading;

  /// 最近一次抓榜失敗的原因；下一次抓到時清掉。有 [chart] 時畫面照樣顯示它。
  final AppError? error;

  /// 音源說這個地區不提供這張榜：沒有 [chart]，首頁不出現。一直算到真的抓到為止，再問
  /// 的途中、問的時候斷網都不變。
  final bool notHere;

  SourceChart _copyWith({
    Chart? chart,
    bool? loading,
    AppError? Function()? error,
  }) => SourceChart(
    manifest: manifest,
    declaration: declaration,
    chart: chart ?? this.chart,
    loading: loading ?? this.loading,
    error: error == null ? this.error : error(),
    notHere: chart == null && notHere,
  );

  SourceChart _notHere(AppError error) => SourceChart(
    manifest: manifest,
    declaration: declaration,
    error: error,
    notHere: true,
  );
}

/// 上次問的時候這個地區不提供的榜。存起來，重開 App 時才不會先出現再消失。
final chartsNotHereProvider = NotifierProvider<ChartsNotHere, Set<ChartRef>>(
  ChartsNotHere.new,
);

class ChartsNotHere extends SavedSetting<Set<ChartRef>> {
  @override
  String get key => 'charts.notHere';

  @override
  Set<ChartRef> get fallback => const {};

  /// `<插件 id>/<榜 id>`，逗號分開；兩種 id 都只有小寫英數、`_`、`-`。
  @override
  String encode(Set<ChartRef> value) =>
      value.map((c) => '${c.pluginId}/${c.chartId}').join(',');

  @override
  ({Set<ChartRef> value})? decode(String raw) {
    final charts = <ChartRef>{};
    for (final part in raw.split(',').where((p) => p.isNotEmpty)) {
      if (part.split('/') case [final pluginId, final chartId]) {
        charts.add((pluginId: pluginId, chartId: chartId));
      } else {
        return null;
      }
    }
    return (value: charts);
  }

  Future<void> mark(ChartRef chart, {required bool notHere}) async {
    if (state.contains(chart) == notHere) return;
    await set(notHere ? {...state, chart} : ({...state}..remove(chart)));
  }
}

/// 所有的榜：依插件的順序，同一個音源的排在一起，照它宣告的順序。
class ChartsState {
  const ChartsState({this.starting = false, this.charts = const []})
    : _all = null;

  ChartsState._of(ChartsState this._all, this.charts)
    : starting = _all.starting;

  /// 只看一個音源時（[only]）原來的那份：有沒有網路要看全部的音源。
  final ChartsState? _all;

  /// 插件還沒載入完，還不知道有哪些榜（畫面照載入中畫）。
  final bool starting;

  final List<SourceChart> charts;

  /// 連不到的音源：有榜因為沒有網路而抓不到。
  List<PluginManifest> get unreachable => {
    for (final c in charts)
      if (c.error is NetworkError) c.manifest.id: c.manifest,
  }.values.toList();

  /// 沒有網路：每個音源都連不到。只有一部分時是那些音源自己的問題（[unreachable]）。
  bool get offline {
    final all = _all ?? this;
    final down = {for (final m in all.unreachable) m.id};
    return down.isNotEmpty &&
        all.charts.every((c) => down.contains(c.manifest.id));
  }

  SourceChart? find(ChartRef ref) =>
      charts.where((c) => c.ref == ref).firstOrNull;

  /// 「今日熱門」（決定 0170）：每個音源的榜接成一份（第一張在前），再輪流各取一首。
  /// 現在聽不到的不放。
  List<Track> get todayHot {
    final bySource = <String, List<Track>>{};
    for (final SourceChart(:manifest, :chart) in charts) {
      (bySource[manifest.id] ??= []).addAll(
        chart?.tracks.where((t) => t.access == null) ?? const [],
      );
    }
    return mixedChart(bySource.values);
  }

  /// 各音源輪流各一張：先是每個音源的第一張，再來是第二張。
  List<SourceChart> get interleaved {
    final bySource = <String, List<SourceChart>>{};
    for (final chart in charts) {
      (bySource[chart.manifest.id] ??= []).add(chart);
    }
    return [
      for (var i = 0; i < charts.length; i++)
        for (final own in bySource.values) ?own.elementAtOrNull(i),
    ];
  }

  /// 只留 [pluginId] 這個音源的；null 是全部。
  ChartsState only(String? pluginId) => pluginId == null
      ? this
      : ChartsState._of(_all ?? this, [
          for (final chart in charts)
            if (chart.manifest.id == pluginId) chart,
        ]);
}

/// 使用者要過幾次（[Charts.refresh]）；背景重試的間隔看它歸零。
final chartsAskedProvider = NotifierProvider<ChartsAsked, int>(ChartsAsked.new);

class ChartsAsked extends Notifier<int> {
  @override
  int build() => 0;

  void add() => state++;
}

final chartsProvider = NotifierProvider<Charts, ChartsState>(Charts.new);

/// 排行榜與它的快取（ARCHITECTURE〈快取〉）：每張榜最後一份存資料庫，先顯示它；
/// 比 [chartStaleAfter] 舊（或沒有）才在背景重抓；[refresh] 不管新舊都重抓（下拉
/// 刷新、重試）。抓不到時留著上次的榜。
class Charts extends Notifier<ChartsState> {
  /// 這一輪 [build] 讀快取的工作；抓榜前等它，免得讀回的舊榜蓋掉新抓的。
  Future<void> _restored = Future.value();

  /// 每次 [build] 加一；上一輪留下的非同步結果不寫進這一輪的狀態。
  int _generation = 0;

  /// 正在抓的榜與它的抓榜工作；再要抓同一張時等這個，不重複抓。
  final _inFlight = <ChartRef, Future<void>>{};

  /// 這次開著時，音源什麼時候說過不提供。
  final _notHereSince = <ChartRef, DateTime>{};

  @override
  ChartsState build() {
    final generation = ++_generation;
    _inFlight.clear();
    _restored = Future.value();
    final hostValue = ref.watch(pluginHostProvider);
    final host = hostValue.value;
    if (host == null) {
      // 插件載入不了（log 由宿主那邊寫）時沒有音源，整區不出現。
      return ChartsState(starting: !hostValue.hasError);
    }
    final notHere = ref.read(chartsNotHereProvider);
    _restored = _restore(generation);
    return ChartsState(
      charts: [
        for (final Plugin(:manifest) in host.plugins)
          for (final chart in manifest.charts)
            SourceChart(
              manifest: manifest,
              declaration: chart,
              loading: true,
              notHere: notHere.contains((
                pluginId: manifest.id,
                chartId: chart.id,
              )),
            ),
      ],
    );
  }

  /// 讀回存著的榜；讀不了只寫 log，當成沒有快取。
  Future<void> _restore(int generation) async {
    // 先讓 build 回傳：沒有資料庫時下面不會等任何東西，就會在 build 裡讀 state。
    await Future<void>.value();
    final store = ref.read(chartStoreProvider);
    var saved = const <ChartRef, Chart>{};
    if (store != null) {
      try {
        saved = await store.load();
      } on Object catch (error, stackTrace) {
        ref
            .read(logProvider)
            .error(
              'Loading the saved charts failed',
              error: error,
              stackTrace: stackTrace,
            );
      }
    }
    if (!ref.mounted || generation != _generation) return;
    state = ChartsState(
      charts: [
        for (final s in state.charts)
          SourceChart(
            manifest: s.manifest,
            declaration: s.declaration,
            chart: s.notHere ? null : saved[s.ref],
            error: s.error,
            notHere: s.notHere,
          ),
      ],
    );
    // 首頁可能在插件載入完之前就叫過 [refreshStale]（那時還沒有榜），這裡補抓
    // 一次；之後首頁再叫時，正在抓的不會重複抓。
    unawaited(_fetchStale());
  }

  /// 首頁出現、網路恢復、切回 App 時叫：沒有榜、比 [chartStaleAfter] 舊、以前的
  /// 版本存的（[Chart.outdated]）、或上次因為沒有網路抓不到的，在背景重抓；這個地區不
  /// 提供的隔 [chartNotHereRetryAfter] 才再問。正在抓的不重複抓。插件還沒載入完時不用再叫：載入完、讀回快取後自己會抓一次。
  Future<void> refreshStale() async {
    await _restored;
    await _fetchStale();
  }

  Future<void> _fetchStale() async {
    final now = ref.read(chartsClockProvider)();
    await _fetchWhere(
      (s) =>
          s.error is NetworkError ||
          switch (s.chart) {
            null when s.notHere => switch (_notHereSince[s.ref]) {
              null => true,
              final since => now.difference(since) > chartNotHereRetryAfter,
            },
            null => true,
            final chart =>
              chart.outdated ||
                  now.difference(chart.fetchedAt) > chartStaleAfter,
          },
      byUser: false,
    );
  }

  /// 使用者要的，不管新舊都重抓，音源還在停（[sourceAccessProvider]）也試一次：
  /// [only] 給了只抓那一張（重試、重新整理），[sources] 給了只抓那些音源的，都沒給
  /// 抓全部（下拉刷新）。正在抓的不重複抓，等它抓完。
  Future<void> refresh({ChartRef? only, Set<String>? sources}) async {
    ref.read(chartsAskedProvider.notifier).add();
    await _restored;
    await _fetchWhere(
      (s) =>
          (only == null || s.ref == only) &&
          (sources == null || sources.contains(s.manifest.id)),
      byUser: true,
    );
  }

  Future<void> _fetchWhere(
    bool Function(SourceChart) which, {
    required bool byUser,
  }) {
    final generation = _generation;
    return Future.wait([
      for (final s in state.charts.where(which))
        if (_inFlight[s.ref] case final running?)
          running
        else
          _inFlight[s.ref] = _fetch(s, generation, byUser).whenComplete(() {
            if (generation == _generation) _inFlight.remove(s.ref);
          }),
    ]);
  }

  Future<void> _fetch(SourceChart asked, int generation, bool byUser) async {
    final (:pluginId, :chartId) = asked.ref;
    // 沒有榜時清掉上次的失敗，畫面從說明回到骨架，看得出正在重試；有榜時留著，
    // 背景重抓的途中照樣寫著沒有網路。
    _update(
      asked.ref,
      (s) => s._copyWith(
        loading: true,
        error: s.chart == null && !s.notHere ? () => null : null,
      ),
    );
    final Chart chart;
    try {
      final tracks = await ref.read(sourceAccessProvider).run(
        pluginId,
        () async {
          final host = await ref.read(pluginHostProvider.future);
          return host.plugins
              .firstWhere((p) => p.manifest.id == pluginId)
              .charts(chartId, limit: chartLength);
        },
        byUser: byUser,
      );
      if (!ref.mounted || generation != _generation) return;
      chart = Chart(tracks: tracks, fetchedAt: ref.read(chartsClockProvider)());
    } on AppError catch (error) {
      if (!ref.mounted || generation != _generation) return;
      if (error case Unavailable(reason: UnavailableReason.region)) {
        _notHereSince[asked.ref] = ref.read(chartsClockProvider)();
        _update(asked.ref, (s) => s._notHere(error));
        await ref
            .read(chartsNotHereProvider.notifier)
            .mark(asked.ref, notHere: true);
        return;
      }
      _update(
        asked.ref,
        (s) => s._copyWith(loading: false, error: () => error),
      );
      return;
    }
    _update(
      asked.ref,
      (s) => s._copyWith(chart: chart, loading: false, error: () => null),
    );
    await ref
        .read(chartsNotHereProvider.notifier)
        .mark(asked.ref, notHere: false);
    await _save(asked.ref, chart);
  }

  /// 存榜；失敗只寫 log，畫面照常顯示這次抓到的。
  Future<void> _save(ChartRef which, Chart chart) async {
    try {
      await ref.read(chartStoreProvider)?.save(which, chart);
    } on Object catch (error, stackTrace) {
      ref
          .read(logProvider)
          .error(
            'Saving the chart ${which.pluginId}/${which.chartId} failed',
            error: error,
            stackTrace: stackTrace,
          );
    }
  }

  void _update(ChartRef which, SourceChart Function(SourceChart) f) {
    state = ChartsState(
      charts: [for (final s in state.charts) s.ref == which ? f(s) : s],
    );
  }
}
