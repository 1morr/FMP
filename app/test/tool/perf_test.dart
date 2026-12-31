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
    'playlist_scroll': 'scrolling a playlist',
    'player_paused': 'player page, paused',
    'home_paused': 'home, paused',
    'away': 'another app in front',
  };

  List<PerfSample> cpus(String name, List<double> values) => [
    for (final cpu in values) sample(name, cpu: cpu),
  ];

  /// 一次讀數，MB：heap、malloc、圖形三塊與實體記憶體；`canvases` 是讀的時候有幾張
  /// 視窗畫布。
  Map<String, num> reading(
    num heap,
    num malloc,
    num graphics, {
    num physical = 320,
    int canvases = 1,
  }) => {
    'canvases': canvases,
    'heap': heap,
    'malloc': malloc,
    'graphics': graphics,
    'physical': physical,
  };

  final before = reading(18.6, 30.5, 47.9);

  PerfSample memory(
    Map<String, num?> start,
    Map<String, num?> end, {
    int played = 300,
    bool drawn = true,
  }) => {
    'songs': 300,
    'played': played,
    'drawn': drawn,
    'before': start,
    'after': end,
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

  test('the 3-hour track only counts while nothing but the progress bar '
      'moves', () {
    PerfResult judged(List<String> alsoMoving, double fps) => judgePerf(
      samples: [
        {...sample('long_track', fps: fps), 'alsoMoving': alsoMoving},
      ],
      memory: null,
      fullScreen: false,
    ).single;
    expect(judged([], 1).verdict, PerfVerdict.pass);
    expect(judged([], 13).verdict, PerfVerdict.fail);
    for (final fps in [1.0, 13.0]) {
      final result = judged(['Equalizer'], fps);
      expect(result.verdict, PerfVerdict.void_);
      expect(result.detail, contains('Equalizer'));
    }
  });

  test('a window that is not drawn never passes', () {
    final results = judge([
      for (var i = 0; i < 4; i++) sample('home_playing', cpu: .5, fps: 0),
      sample('home_playing', cpu: .5, fps: 0, drawn: false),
      sample('queue_scroll', fps: 0, drawn: false),
      sample('long_track', fps: 0, drawn: false),
    ], changed: memory(before, before, drawn: false));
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
    ], changed: memory(before, before, played: 3, drawn: false));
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
    // 舊工具只有實體記憶體，沒有回收過的讀數。
    final result = judge(
      [],
      changed: {
        'songs': 300,
        'played': 300,
        'drawn': true,
        'start': [398.1],
        'end': [376.9],
      },
    ).single;
    expect(result.verdict, PerfVerdict.void_);
    expect(result.detail, contains(older));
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

  test('playing without a single frame was not read', () {
    for (final name in ['home_playing', 'player_playing', 'queue_scroll']) {
      for (final result in judge([sample(name, fps: 0)])) {
        expect(result.verdict, PerfVerdict.void_, reason: '$result');
        expect(result.detail, contains('could not be read'));
      }
    }
    // 暫停著、別的 App 在前面時，一格都不畫才是對的。
    for (final name in ['player_paused', 'home_paused', 'away']) {
      expect(judge([sample(name, fps: 0)]).single.verdict, PerfVerdict.pass);
    }
  });

  test('one slow frame while scrolling fails', () {
    PerfVerdict at(int slow) =>
        judge([sample('queue_scroll', slow: slow)]).single.verdict;
    expect(at(0), PerfVerdict.pass);
    expect(at(1), PerfVerdict.fail);
  });

  group('memory still held after 300 songs', () {
    PerfResult of(Map<String, num?> end) =>
        judge([], changed: memory(before, end)).single;

    test('what one build normally adds passes', () {
      final result = of(reading(19.2, 31.8, 47.9, physical: 335));
      expect(result.verdict, PerfVerdict.pass);
      expect(
        result.detail,
        contains('1.9 MB (Dart 0.6, malloc 1.3, graphics 0)'),
      );
    });

    test('200 KB a song fails, wherever it is held', () {
      for (final end in [
        reading(78.6, 30.5, 47.9),
        reading(18.6, 90.5, 47.9),
        reading(18.6, 30.5, 107.9),
        reading(38.6, 50.5, 67.9),
      ]) {
        expect(of(end).verdict, PerfVerdict.fail, reason: '$end');
      }
    });

    test('the limit is 30 MB for the three together', () {
      expect(of(reading(28.6, 40.5, 57.9)).verdict, PerfVerdict.pass);
      expect(of(reading(29.6, 40.5, 57.9)).verdict, PerfVerdict.fail);
    });

    test('a reading with spare window canvases does not count', () {
      // 少兩張畫布（−30.7 MB）剛好蓋掉一半的漏。
      final leaking = reading(18.6, 90.5, 47.9);
      for (final (start, end) in [
        (reading(18.6, 30.5, 78.6, canvases: 3), leaking),
        (before, reading(18.6, 30.5, 63.3, canvases: 2)),
        (before, reading(18.6, 30.5, 32.5, canvases: 0)),
      ]) {
        final result = judge([], changed: memory(start, end)).single;
        expect(result.verdict, PerfVerdict.void_, reason: '$start $end');
        expect(result.detail, contains('window canvases'));
      }
    });

    test('a hair over a limit fails and shows it', () {
      final total = of(reading(18.6, 30.5, 77.92));
      expect(total.verdict, PerfVerdict.fail);
      expect(total.detail, startsWith('30.1 MB'));
      const over = PerfLimits.physicalGrowth + .020352;
      expect(
        of(reading(18.6, 30.5, 47.9, physical: 320 + over)).verdict,
        PerfVerdict.fail,
      );
    });

    test('pages from outside the three are caught by physical memory', () {
      const limit = PerfLimits.physicalGrowth;
      PerfResult at(double more) =>
          of(reading(18.6, 30.5, 47.9, physical: 320 + more));
      expect(at(limit).verdict, PerfVerdict.pass);
      expect(at(limit + 1).verdict, PerfVerdict.fail);
      expect(at(75.1).verdict, PerfVerdict.fail);
      expect(at(75.1).detail, contains('physical memory 75.1 MB, limit'));
      // 實體記憶體變少也不能抵掉三塊的漏。
      expect(
        of(reading(78.6, 30.5, 47.9, physical: 250)).verdict,
        PerfVerdict.fail,
      );
    });

    test('a part that could not be read does not count', () {
      for (final part in ['heap', 'malloc', 'graphics', 'physical']) {
        final result = of({...before, part: null});
        expect(result.verdict, PerfVerdict.void_);
        expect(result.detail, contains('could not be read'));
        expect(of({...before, part: 0}).verdict, PerfVerdict.void_);
      }
    });

    test('a reading from before the canvases were counted is not judged', () {
      final result = of({...before}..remove('canvases'));
      expect(result.verdict, PerfVerdict.void_);
      expect(result.detail, contains('older perf tool'));
    });
  });

  test('a song that never played fails, whatever the memory', () {
    for (final played in [0, 150, 299]) {
      final result = judge(
        [],
        changed: memory(before, before, played: played),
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

    test('a GPU number no scroll can have is one that was not read', () {
      for (final gpu in [0.0, -4.0, double.nan]) {
        final result = of([scroll(20), scroll(gpu), scroll(20)]);
        expect(result.verdict, PerfVerdict.void_, reason: '$gpu');
        expect(result.detail, contains('could not be read'));
        // 另外兩次都超過門檻時，也不能靠它變成別的結果。
        expect(
          of([scroll(35), scroll(gpu), scroll(35)]).verdict,
          PerfVerdict.void_,
        );
      }
    });

    test('a scroll without a single frame was not read', () {
      final result = of([scroll(20), scroll(20)..['fps'] = 0, scroll(20)]);
      expect(result.verdict, PerfVerdict.void_);
      expect(result.detail, contains('could not be read'));
    });

    test('one that did not scroll fails, whatever happened to the others', () {
      for (final other in [
        scroll(null),
        scroll(-1),
        scroll(1, drawn: false),
        scroll(20)..remove('wheel'),
      ]) {
        final result = of([scroll(5, scrolled: 0), other, scroll(20)]);
        expect(result.verdict, PerfVerdict.fail, reason: '$other');
        expect(result.detail, contains('the list moved'));
      }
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
