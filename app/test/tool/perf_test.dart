import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/perf.dart';

/// 性能檢查怎麼從數字判定過不過（決定 0134、0144）；量數字的那一段要開 App，
/// 由 `dart run tool/perf.dart` 自己跑。
void main() {
  PerfSample sample(
    String name, {
    double cpu = 5,
    double? gpu = 5,
    double fps = 20,
    int slow = 0,
    bool drawn = true,
    List<String>? states,
    int? moved,
    int tracks = 1,
    double scrolled = 12000,
  }) => {
    'name': name,
    'seconds': 1.5,
    // 沒特別說時，播放的狀態就是那一段該有的樣子。
    'states': states ?? [pausedSegments.contains(name) ? 'paused' : 'playing'],
    'moved': moved ?? (pausedSegments.contains(name) ? 0 : 1500),
    'tracks': tracks,
    if (name.endsWith('scroll')) ...{'wheel': 12000, 'scrolled': scrolled},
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
    List<double> start,
    List<double> end, {
    int played = 300,
    bool drawn = true,
  }) => {
    'songs': 300,
    'played': played,
    'drawn': drawn,
    'start': start,
    'end': end,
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
    ], changed: memory([400], [400], drawn: false));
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
      List<String>? states,
      int? moved,
      int tracks = 1,
      bool drawn = true,
    }) => sample(
      name,
      cpu: .5,
      fps: 0,
      states: states,
      moved: moved,
      tracks: tracks,
      drawn: drawn,
    );

    for (final name in segments.keys.where(
      (n) => !pausedSegments.contains(n),
    )) {
      test('$name: paused, failed, stuck or on another track', () {
        fails(
          name,
          low(name, states: ['playing', 'paused']),
          'playing → paused',
        );
        fails(
          name,
          low(name, states: ['paused', 'playing']),
          'paused → playing',
        );
        fails(
          name,
          low(name, states: ['playing', 'failed']),
          'playing → failed',
        );
        fails(name, low(name, states: ['none']), 'none');
        // 頭尾都在播，中間停過。
        fails(
          name,
          low(name, states: ['playing', 'paused', 'playing']),
          'playing → paused → playing',
        );
        fails(
          name,
          low(name, states: ['playing', 'buffering', 'playing']),
          'playing → buffering → playing',
        );
        // 說在播，位置卻停過。
        fails(name, low(name, moved: 0), 'moved 0 ms');
        fails(name, low(name, moved: 1000), 'moved 1000 ms');
        fails(name, low(name, tracks: 2), 'another track');
      });
    }

    for (final name in pausedSegments.where(segments.containsKey)) {
      test('$name: still playing', () {
        fails(
          name,
          low(name, states: ['playing', 'paused']),
          'playing → paused',
        );
        fails(
          name,
          low(name, states: ['paused', 'playing', 'paused']),
          'paused → playing → paused',
        );
        fails(name, low(name, moved: 1500), 'moved 1500 ms');
      });
    }
  });

  test('a window that is not drawn does not count, whatever else is wrong', () {
    final results = judge([
      sample('queue_scroll', scrolled: 0, drawn: false),
      sample('home_playing', states: ['playing', 'paused'], drawn: false),
    ], changed: memory([400], [400], played: 3, drawn: false));
    expect(results, hasLength(4));
    for (final result in results) {
      expect(result.verdict, PerfVerdict.void_, reason: '$result');
      expect(result.detail, contains('not being drawn'));
    }
    expect(perfExitCode(results), 2);
  });

  test('numbers from an app built by an older tool are shown, not judged', () {
    const older = 'the app was built by an older perf tool';
    for (final field in ['states', 'tracks', 'moved']) {
      final results = judge([sample('home_playing', cpu: 9)..remove(field)]);
      expect(results, hasLength(2));
      for (final result in results) {
        expect(result.verdict, PerfVerdict.void_, reason: '$result');
        expect(result.detail, contains(older));
      }
      expect(results.first.detail, contains('9%'));
    }
    for (final field in ['wheel', 'scrolled']) {
      final result = judge([sample('queue_scroll')..remove(field)]).single;
      expect(result.verdict, PerfVerdict.void_);
      expect(result.detail, contains(older));
    }
    final result = judge(
      [],
      changed: {
        'songs': 300,
        'silent': 0,
        'drawn': true,
        'megabytes': [398.1, 420.0, 376.9],
      },
    ).single;
    expect(result.verdict, PerfVerdict.void_);
    expect(result.detail, allOf(contains(older), contains('398.1 → 376.9 MB')));
    expect(perfExitCode([result]), 2);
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

  test('memory compares song 0 with the last song', () {
    PerfResult of(List<double> start, List<double> end, {int played = 300}) =>
        judge([], changed: memory(start, end, played: played)).single;
    // 其中一次剛好碰上垃圾回收，不左右結果。
    expect(of([430, 431, 432], [433, 520, 434]).verdict, PerfVerdict.pass);
    expect(of([400, 400, 400], [430, 430, 430]).verdict, PerfVerdict.pass);
    final leaking = of([400, 400, 400], [433, 433, 433]);
    expect(leaking.verdict, PerfVerdict.fail);
    expect(leaking.detail, contains('33 MB (400 → 433)'));
  });

  test('a song that never played fails, whatever the memory', () {
    for (final played in [0, 150, 299]) {
      final result = judge(
        [],
        changed: memory([400], [400], played: played),
      ).single;
      expect(result.verdict, PerfVerdict.fail);
      expect(result.detail, contains('song ${played + 1} of 300 never played'));
    }
  });

  test('a list that does not scroll fails', () {
    PerfResult of(double scrolled) =>
        judge([sample('queue_scroll', scrolled: scrolled)]).single;
    expect(of(11000).verdict, PerfVerdict.pass);
    for (final scrolled in [0.0, 500.0, 5900.0]) {
      expect(of(scrolled).verdict, PerfVerdict.fail);
      expect(of(scrolled).detail, contains('the list moved'));
    }
    final home = judge([sample('home_scroll', scrolled: 0)], fullScreen: true);
    expect(home.single.verdict, PerfVerdict.fail);
  });

  test('GPU limits only count at full screen, and only they do there', () {
    final samples = [
      for (var i = 0; i < 3; i++) sample('home_scroll', gpu: 31),
      // 決定 0134 的 CPU 門檻是一般視窗的。
      sample('player_playing', gpu: 9, cpu: 40),
      sample('home_playing', cpu: 40, fps: 60),
    ];
    expect(judge(samples).map((r) => r.name).join(), isNot(contains('GPU')));
    final results = judge(samples, fullScreen: true);
    expect(results.map((r) => r.name), everyElement(endsWith('GPU')));
    expect(results.map((r) => r.verdict), [PerfVerdict.fail, PerfVerdict.pass]);
    expect(isFullScreen5K(2560, 1320, 2), isTrue);
    expect(isFullScreen5K(2560, 1440, 1), isFalse);
    expect(isFullScreen5K(1280, 720, 2), isFalse);
  });

  test('a GPU number that could not be read does not count', () {
    final results = judge([sample('home_scroll', gpu: null)], fullScreen: true);
    expect(results.single.verdict, PerfVerdict.void_);
    expect(results.single.detail, contains('could not be read'));
  });

  group('scrolling home at full screen: the median of three', () {
    PerfResult of(List<PerfSample> samples) =>
        judge(samples, fullScreen: true).single;
    PerfSample scroll(double? gpu, {bool drawn = true, double? scrolled}) =>
        sample(
          'home_scroll',
          gpu: gpu,
          drawn: drawn,
          scrolled: scrolled ?? 12000,
        );

    test('30% is the limit, one of three over it does not decide', () {
      PerfVerdict at(List<double> values) =>
          of([for (final gpu in values) scroll(gpu)]).verdict;
      expect(at([24, 25, 26]), PerfVerdict.pass);
      expect(at([30, 30, 30]), PerfVerdict.pass);
      expect(at([24, 32, 25]), PerfVerdict.pass);
      expect(at([24, 31, 32]), PerfVerdict.fail);
      // 差到 15 個百分點以上、又落在門檻兩邊：有東西在干擾。
      expect(at([24, 25, 41]), PerfVerdict.void_);
    });

    test('one that could not be read or drawn voids all three', () {
      final unread = of([scroll(20), scroll(null), scroll(20)]);
      expect(unread.verdict, PerfVerdict.void_);
      expect(unread.detail, contains('could not be read'));
      final hidden = of([scroll(20), scroll(1, drawn: false), scroll(20)]);
      expect(hidden.verdict, PerfVerdict.void_);
      expect(hidden.detail, contains('1 of 3'));
    });

    test('one that did not scroll fails all three', () {
      final result = of([scroll(20), scroll(5, scrolled: 0), scroll(20)]);
      expect(result.verdict, PerfVerdict.fail);
      expect(result.detail, contains('1 of 3'));
    });

    test('fewer than three never pass', () {
      for (final values in [
        [5.0],
        [5.0, 6.0],
      ]) {
        final result = of([for (final gpu in values) scroll(gpu)]);
        expect(result.verdict, PerfVerdict.void_);
        expect(result.detail, contains('${values.length} of 3'));
      }
    });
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
    // 讀不到不是 0。
    expect(gpuNanoseconds(ioreg, 7), isNull);
    expect(gpuNanoseconds('', 42), isNull);
  });
}
