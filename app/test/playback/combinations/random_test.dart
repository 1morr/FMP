import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'scenario.dart';

/// 隨機的 12 步。平常的種子固定，每次都一樣；換一批或只重跑一個：
///
///     FMP_SEED=5000 FMP_RUNS=20000 flutter test test/playback/combinations/random_test.dart
///     FMP_SEED=123 FMP_RUNS=1 flutter test test/playback/combinations/random_test.dart
void main() {
  test('twelve random operations', () {
    final first = int.parse(Platform.environment['FMP_SEED'] ?? '0');
    final runs = int.parse(Platform.environment['FMP_RUNS'] ?? '1500');
    final seeds = Expando<int>();
    final (:count, hits: _) = runAll(
      [
        for (var seed = first; seed < first + runs; seed++)
          () {
            final scenario = randomly(seed);
            seeds[scenario] = seed;
            return scenario;
          }(),
      ],
      replay: (scenario) =>
          '重跑：FMP_SEED=${seeds[scenario]} FMP_RUNS=1 flutter test '
          'test/playback/combinations/random_test.dart（縮短前 12 步）',
    );
    // ignore: avoid_print
    print('隨機：$count 條，種子 $first 到 ${first + runs - 1}');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
