import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/charts/play_chart.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';

/// 整份播一張還沒抓到的榜（決定 0170）：先抓，抓到才播。
void main() {
  final manifest = PluginManifest.parse('''
    {"id": "p", "name": "P", "version": "1.0.0", "capabilities": ["charts"],
     "charts": [{"id": "top", "title": {"en": "Top"}}],
     "domains": ["api.example.com"]}''');
  const ChartRef top = (pluginId: 'p', chartId: 'top');
  late _Charts charts;
  late ProviderContainer c;
  var started = 0;

  setUp(() {
    started = 0;
    charts = _Charts(manifest);
    c = ProviderContainer(
      overrides: [
        chartsProvider.overrideWith(() => charts),
        playbackProvider.overrideWith(_SilentPlayback.new),
      ],
    );
    addTearDown(c.dispose);
  });

  Future<AppError?> play() =>
      c.read(playChartProvider).chart(top, onStarted: () => started++);
  int queued() => c.read(queueProvider).entries.length;

  test('it shows as starting while the chart is fetched, then plays', () async {
    final done = play();
    await Future<void>.delayed(Duration.zero);
    expect(c.read(startingSourceProvider), top);
    expect(started, 0);
    charts.arrive(3);
    expect(await done, isNull);
    expect((queued(), started), (3, 1));
    expect(c.read(playingSourceProvider), top);
  });

  test('clearing the queue meanwhile calls it off', () async {
    final done = play();
    await Future<void>.delayed(Duration.zero);
    await c.read(queueProvider.notifier).clear();
    charts.arrive(3);
    expect(await done, isNull);
    expect((queued(), started), (0, 0));
  });

  test('when it cannot be fetched it says why and leaves the queue '
      'alone', () async {
    final done = play();
    await Future<void>.delayed(Duration.zero);
    charts.fail(const NetworkError());
    expect(await done, isA<NetworkError>());
    expect((queued(), started), (0, 0));
    expect(c.read(startingSourceProvider), isNull);
  });
}

class _Charts extends Charts {
  _Charts(this._manifest);

  final PluginManifest _manifest;
  final _fetched = Completer<void>();

  SourceChart _chart({Chart? chart, AppError? error}) => SourceChart(
    manifest: _manifest,
    declaration: _manifest.charts.single,
    chart: chart,
    error: error,
  );

  @override
  ChartsState build() => ChartsState(charts: [_chart()]);

  @override
  Future<void> refresh({ChartRef? only, Set<String>? sources}) =>
      _fetched.future;

  void arrive(int songs) {
    state = ChartsState(
      charts: [
        _chart(
          chart: Chart(
            fetchedAt: DateTime(2026),
            tracks: [
              for (var i = 0; i < songs; i++)
                Track(
                  ref: TrackRef(pluginId: 'p', trackId: '$i'),
                  title: '$i',
                  author: '',
                ),
            ],
          ),
        ),
      ],
    );
    _fetched.complete();
  }

  void fail(AppError error) {
    state = ChartsState(charts: [_chart(error: error)]);
    _fetched.complete();
  }
}

class _SilentPlayback extends Playback {
  @override
  PlaybackState? build() => null;

  @override
  Future<void> playFromStart(Track track, {Object? item}) async =>
      state = PlaybackState(track: track, status: PlaybackStatus.playing);

  @override
  Future<void> stop() async => state = null;

  @override
  void preloadNext(Track? track) {}
}
