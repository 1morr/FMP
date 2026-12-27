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
  }) => {
    'name': name,
    'cpu': cpu,
    'gpu': gpu,
    'fps': fps,
    'slow': slow,
    'drawn': drawn,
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
    expect(of(steady, silent: 100).verdict, PerfVerdict.void_);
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
