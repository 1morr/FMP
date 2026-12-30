import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';

/// 今日熱門（決定 0170）：各張榜輪流各取一首。
void main() {
  Chart chart(String names) => Chart(
    fetchedAt: DateTime(2026),
    tracks: [
      for (final name in names.split(''))
        Track(
          ref: TrackRef(pluginId: 'p', trackId: name),
          title: name,
          author: '',
        ),
    ],
  );
  String mix(List<String> charts, {int limit = 100}) =>
      mixedChart(charts.map(chart), limit: limit).map((t) => t.title).join();

  test(
    'takes one from each chart in turn, and goes on with the longer ones',
    () {
      expect(mix(['abcd', 'x', '12']), 'ax1b2cd');
    },
  );

  test('a song on two charts counts once, and its chart gives the next', () {
    expect(mix(['ab', 'ac', 'ad']), 'acdb');
  });

  test('stops at the limit; nothing to mix is nothing', () {
    expect(mix(['abc', 'xyz'], limit: 3), 'axb');
    expect(mix([]), '');
    expect(mix(['', '']), '');
  });
}
