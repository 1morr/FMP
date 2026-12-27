import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/perf.dart';

/// 性能檢查怎麼從數字判定過不過（決定 0134、0144）；量數字的那一段要開 App，
/// 由 `dart run tool/perf.dart` 自己跑。
void main() {
  PerfSample sample(
    String name, {
    double cpu = 5,
    double gpu = 5,
    double fps = 20,
    int slow = 0,
    bool drawn = true,
    String? before,
    String? after,
    int? moved,
    bool sameTrack = true,
  }) => {
    'name': name,
    'seconds': 1.5,
    // 沒特別說時，播放的狀態就是那一段該有的樣子。
    'before': before ?? (pausedSegments.contains(name) ? 'paused' : 'playing'),
    'after': after ?? (pausedSegments.contains(name) ? 'paused' : 'playing'),
    'moved': moved ?? (pausedSegments.contains(name) ? 0 : 1500),
    'sameTrack': sameTrack,
    'cpu': cpu,
    'gpu': gpu,
    'fps': fps,
    'slow': slow,
    'drawn': drawn,
  };

  const segments = {
    'home_playing': 'home, playing',
    'player_playing': 'player page, playing',
    'long_track': '3-hour track',
    'queue_scroll': 'scrolling a queue',
    'player_paused': 'player page, paused',
    'home_paused': 'home, paused',
    'away': 'another app in front',
  };

  List<PerfSample> cpus(String name, List<double> values) => [
    for (final cpu in values) sample(name, cpu: cpu),
  ];

  PerfSample memory(
    List<double> megabytes, {
    int silent = 0,
    bool drawn = true,
  }) => {
    'songs': 300,
    'silent': silent,
    'drawn': drawn,
    'megabytes': megabytes,
  };

  List<PerfResult> judge(
    List<PerfSample> samples, {
    PerfSample? changed,
    bool fullScreen = false,
  }) => judgePerf(samples: samples, memory: changed, fullScreen: fullScreen);

  PerfVerdict cpuOf(String name, List<double> values) =>
      judge(cpus(name, values))
          .firstWhere((r) => r.name.contains('CPU'))
          .verdict;

  test('the median decides, one busy moment does not', () {
    expect(cpuOf('home_playing', [9, 10, 9, 11, 13]), PerfVerdict.pass);
    expect(cpuOf('home_playing', [13, 14, 13, 14, 12]), PerfVerdict.fail);
    expect(cpuOf('player_playing', [13, 14, 13, 14, 12]), PerfVerdict.pass);
    expect(cpuOf('player_paused', [13, 14, 13, 14, 12.5]), PerfVerdict.fail);
    expect(cpuOf('home_paused', [13, 14, 13, 14, 12.5]), PerfVerdict.fail);
  });

  test('numbers on both sides and far apart do not count', () {
    final results = judge(cpus('home_playing', [6, 8, 11, 16, 22]));
    expect(results.first.verdict, PerfVerdict.void_);
    expect(results.first.detail, contains('too scattered'));
    // 散，但全部都不過：就是不過。
    expect(cpuOf('home_playing', [20, 25, 30, 35, 40]), PerfVerdict.fail);
  });

  test('a window that is not drawn never passes', () {
    final results = judge([
      for (var i = 0; i < 4; i++) sample('home_playing', cpu: .5, fps: 0),
      sample('home_playing', cpu: .5, fps: 0, drawn: false),
      sample('queue_scroll', fps: 0, drawn: false),
      sample('long_track', fps: 0, drawn: false),
    ], changed: memory([400, 400], drawn: false));
    expect(results, hasLength(5));
    expect(results.map((r) => r.verdict).toSet(), {PerfVerdict.void_});
    expect(perfExitCode(results), 2);
  });

  group('playback that is not in the state the segment needs never passes', () {
    /// [name] 的五次裡有一次是 [wrong]，其他都對、數字都很低。
    void fails(String name, PerfSample wrong, String reason) {
      final good = sample(name, cpu: .5, fps: 0);
      final results = judge([good, good, wrong, good, good]);
      expect(results, isNotEmpty);
      for (final result in results) {
        expect(result.name, startsWith(segments[name]!));
        expect(result.verdict, PerfVerdict.fail, reason: '$result');
        expect(result.detail, contains(reason));
      }
      expect(perfExitCode(results), 1);
    }

    PerfSample low(
      String name, {
      String? before,
      String? after,
      int? moved,
      bool sameTrack = true,
      bool drawn = true,
    }) => sample(
      name,
      cpu: .5,
      fps: 0,
      before: before,
      after: after,
      moved: moved,
      sameTrack: sameTrack,
      drawn: drawn,
    );

    for (final name in segments.keys.where(
      (n) => !pausedSegments.contains(n),
    )) {
      test('$name: paused, failed, stuck or on another track', () {
        fails(name, low(name, after: 'paused'), 'playing → paused');
        fails(name, low(name, before: 'paused'), 'paused → playing');
        fails(name, low(name, after: 'failed'), 'playing → failed');
        fails(name, low(name, after: 'none'), 'playing → none');
        fails(name, low(name, moved: 0), 'moved 0 ms');
        // 停了一大半才又動。
        fails(name, low(name, moved: 700), 'moved 700 ms');
        fails(name, low(name, moved: -4000), 'moved -4000 ms');
        fails(name, low(name, sameTrack: false), 'another track');
        // 又被蓋住：播放壞了比「這次不算」重要。
        fails(
          name,
          low(name, after: 'paused', drawn: false),
          'playing → paused',
        );
      });
    }

    for (final name in pausedSegments.where(segments.containsKey)) {
      test('$name: still playing', () {
        fails(name, low(name, before: 'playing'), 'playing → paused');
        fails(name, low(name, after: 'playing'), 'paused → playing');
        fails(name, low(name, moved: 1500), 'moved 1500 ms');
      });
    }

    test('a sample that does not say', () {
      final silent = sample('home_playing')
        ..remove('before')
        ..remove('after')
        ..remove('moved');
      expect(judge([silent]).map((r) => r.verdict).toSet(), {PerfVerdict.fail});
    });
  });

  test('a report that comes a little late is still playing', () {
    // 播放器一秒回報 5 次，兩頭各可能差一次。
    final results = judge([sample('home_playing', moved: 1100)]);
    expect(results.map((r) => r.verdict).toSet(), {PerfVerdict.pass});
  });

  test('an equalizer that repaints on every frame fails at 60 Hz too', () {
    final results = judge([
      for (var i = 0; i < 5; i++) sample('home_playing', cpu: 11, fps: 60),
    ]);
    expect(
      results.where((r) => r.verdict == PerfVerdict.fail).single.name,
      'home, playing: frames per second',
    );
  });

  test('a 3-hour track must stay under two frames a second', () {
    PerfVerdict at(double fps) =>
        judge([sample('long_track', fps: fps)]).single.verdict;
    expect(at(1.8), PerfVerdict.pass);
    expect(at(2), PerfVerdict.fail);
  });

  test('one slow frame while scrolling fails', () {
    PerfVerdict at(int slow) =>
        judge([sample('queue_scroll', slow: slow)]).single.verdict;
    expect(at(0), PerfVerdict.pass);
    expect(at(1), PerfVerdict.fail);
  });

  test('memory compares the two ends, not one sample', () {
    PerfResult of(List<double> mb, {int silent = 0}) =>
        judge([], changed: memory(mb, silent: silent)).single;
    final steady = [for (var i = 0; i < 31; i++) 430.0 + i % 3];
    expect(of(steady).verdict, PerfVerdict.pass);
    expect(of([...steady]..[30] = 520).verdict, PerfVerdict.pass);
    final leaking = [for (var i = 0; i < 31; i++) 430.0 + i * 2];
    expect(of(leaking).verdict, PerfVerdict.fail);
    expect(of(leaking).detail, contains('52 MB'));
    for (final silent in [1, 15, 100]) {
      final result = of(steady, silent: silent);
      expect(result.verdict, PerfVerdict.fail, reason: '$silent silent');
      expect(result.detail, contains('$silent of 300 songs never played'));
    }
  });

  test('GPU limits only count at full screen', () {
    final samples = [
      sample('home_scroll', gpu: 13),
      sample('player_playing', gpu: 9),
    ];
    expect(judge(samples).map((r) => r.name).join(), isNot(contains('GPU')));
    final results = judge(samples, fullScreen: true);
    expect(
      [
        for (final r in results)
          if (r.name.endsWith('GPU')) r.verdict,
      ],
      [PerfVerdict.fail, PerfVerdict.pass],
    );
    expect(isFullScreen5K(2560, 1320, 2), isTrue);
    expect(isFullScreen5K(2560, 1440, 1), isFalse);
    expect(isFullScreen5K(1280, 720, 2), isFalse);
  });

  test('exit codes', () {
    PerfResult r(PerfVerdict v) => PerfResult('x', v, '');
    expect(perfExitCode([r(PerfVerdict.pass)]), 0);
    expect(perfExitCode([r(PerfVerdict.void_), r(PerfVerdict.fail)]), 1);
    expect(perfExitCode([r(PerfVerdict.pass), r(PerfVerdict.void_)]), 2);
    expect(perfExitCode([]), 2);
  });

  test('GPU time adds up the clients of that process only', () {
    const ioreg = '''
+-o AGXDeviceUserClient  <class AGXDeviceUserClient>
    {
      "AppUsage" = ({"API"="Metal","lastSubmittedTime"=5,"accumulatedGPUTime"=100},{"API"="Metal","accumulatedGPUTime"=20})
      "IOUserClientCreator" = "pid 42, FMP Dev"
    }

+-o AGXDeviceUserClient  <class AGXDeviceUserClient>
    {
      "AppUsage" = ({"API"="Metal","accumulatedGPUTime"=7000})
      "IOUserClientCreator" = "pid 421, WindowServer"
    }

+-o AGXDeviceUserClient  <class AGXDeviceUserClient>
    {
      "IOUserClientCreator" = "pid 42, FMP Dev"
      "AppUsage" = ({"API"="Metal","accumulatedGPUTime"=3})
    }
''';
    expect(gpuNanoseconds(ioreg, 42), 123);
    expect(gpuNanoseconds(ioreg, 7), 0);
  });
}
