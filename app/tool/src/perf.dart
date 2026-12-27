import 'dart:math' as math;

/// 一項檢查的結果。
enum PerfVerdict {
  pass('ok'),
  fail('FAIL'),

  /// 這次不算：視窗沒有畫面，或數字散得看不出過不過。
  void_('VOID');

  const PerfVerdict(this.label);

  final String label;
}

class PerfResult {
  const PerfResult(this.name, this.verdict, this.detail);

  final String name;
  final PerfVerdict verdict;
  final String detail;

  @override
  String toString() => '${verdict.label.padRight(4)} $name: $detail';
}

/// App 端（`tool/perf/main.dart`）送回來的一段；`gpu` 由量的這一端補上。
typedef PerfSample = Map<String, Object?>;

/// 該暫停著量的段落；其他的都要一直在播。
const pausedSegments = {'player_paused', 'home_paused', 'away', 'back'};

/// 量這一筆時播放不是該有的樣子就說哪裡不對，對的是 null。沒在播時格數與 CPU 都
/// 變低，光看數字反而最漂亮。
///
/// `before`、`after` 是頭尾的播放狀態，`moved` 是位置往前幾毫秒，`sameTrack` 是
/// 頭尾同一首。
String? playbackProblem(PerfSample sample) {
  final before = sample['before'];
  final after = sample['after'];
  final moved = (sample['moved'] as num?)?.toDouble();
  final paused = pausedSegments.contains(sample['name']);
  final wanted = paused ? 'paused' : 'playing';
  if (before != wanted || after != wanted) {
    return 'playback went $before → $after, it has to stay $wanted';
  }
  if (sample['sameTrack'] != true) return 'playback went to another track';
  final millis = (sample['seconds']! as num) * 1000;
  // 位置一秒回報 5 次，頭尾各可能差一次；走不到一半就是中間停過。
  final ok =
      moved != null && (paused ? moved.abs() < 100 : moved >= millis / 2);
  return ok
      ? null
      : 'the position moved ${moved?.round()} ms in ${millis.round()} ms '
            'while $wanted';
}

/// 決定 0134 與 0144 的門檻。CPU 與 GPU 是百分比，一個 CPU 核心算 100。
abstract final class PerfLimits {
  static const homeCpu = 12.0;
  static const playerCpu = 18.0;
  static const pausedCpu = 12.0;

  /// 首頁放歌時一秒最多畫幾格：等化器 12 格加上進度條。CPU 的數字跟著螢幕的
  /// 更新率走，60 Hz 時裝飾性動畫每格都重畫也可能壓在 12% 以下，格數看得出來。
  static const homeFps = 30.0;

  /// 3 小時的長片一秒畫不到幾格。
  static const longTrackFps = 2.0;
  static const slowScrollFrames = 0;
  static const memoryGrowth = 30.0;
  static const fullScreenScrollGpu = 12.0;
  static const fullScreenPlayerGpu = 10.0;
}

/// 視窗夠不夠格當「2560×1440 @2x 全螢幕」：高度少掉選單列那一條。
bool isFullScreen5K(num width, num height, num scale) =>
    width >= 2560 && height >= 1320 && scale == 2;

/// 把一次量測換成每項的結果。只列量到的段落。
List<PerfResult> judgePerf({
  required List<PerfSample> samples,
  required PerfSample? memory,
  required bool fullScreen,
}) {
  List<PerfSample> of(String name) => [
    for (final s in samples)
      if (s['name'] == name) s,
  ];
  final results = <PerfResult>[];
  void limit(
    String title,
    String segment,
    String key,
    double max, {
    String unit = '%',
    bool below = false,
  }) {
    final own = of(segment);
    if (own.isEmpty) return;
    results.add(
      _judge(title, own, key: key, max: max, unit: unit, below: below),
    );
  }

  limit('home, playing: CPU', 'home_playing', 'cpu', PerfLimits.homeCpu);
  limit(
    'home, playing: frames per second',
    'home_playing',
    'fps',
    PerfLimits.homeFps,
    unit: '',
  );
  limit(
    'player page, playing: CPU',
    'player_playing',
    'cpu',
    PerfLimits.playerCpu,
  );
  limit(
    'player page, paused: CPU',
    'player_paused',
    'cpu',
    PerfLimits.pausedCpu,
  );
  limit('home, paused: CPU', 'home_paused', 'cpu', PerfLimits.pausedCpu);
  limit('another app in front: frames per second', 'away', 'fps', 0, unit: '');
  limit(
    '3-hour track: frames per second',
    'long_track',
    'fps',
    PerfLimits.longTrackFps,
    unit: '',
    below: true,
  );
  limit(
    'scrolling a queue of 1,200: frames over 16.7 ms',
    'queue_scroll',
    'slow',
    PerfLimits.slowScrollFrames.toDouble(),
    unit: '',
  );
  if (fullScreen) {
    limit(
      'full screen, scrolling home: GPU',
      'home_scroll',
      'gpu',
      PerfLimits.fullScreenScrollGpu,
    );
    limit(
      'full screen, player page playing: GPU',
      'player_playing',
      'gpu',
      PerfLimits.fullScreenPlayerGpu,
    );
  }
  if (memory != null) results.add(_judgeMemory(memory));
  return results;
}

PerfResult _judge(
  String title,
  List<PerfSample> samples, {
  required String key,
  required double max,
  required String unit,
  required bool below,
}) {
  // 音源是本機的：播不下去是播放壞了，不是環境，所以是不過，不是不算；也比視窗
  // 有沒有畫面先看。
  final problems = [for (final s in samples) ?playbackProblem(s)];
  if (problems.isNotEmpty) {
    return PerfResult(
      title,
      PerfVerdict.fail,
      '${problems.first} (${problems.length} of ${samples.length})',
    );
  }
  final hidden = samples.where((s) => s['drawn'] != true).length;
  if (hidden > 0) {
    return PerfResult(
      title,
      PerfVerdict.void_,
      'the window was not being drawn in $hidden of ${samples.length} '
      '(covered, or the display is off)',
    );
  }
  final values = [for (final s in samples) (s[key]! as num).toDouble()]..sort();
  final middle = median(values);
  final low = values.first;
  final high = values.last;
  final limit = below ? 'under' : 'limit';
  final shown =
      '${_n(middle)}$unit (${_n(low)}–${_n(high)}, n=${values.length}), '
      '$limit ${_n(max)}$unit';
  // 有的過、有的不過，而且差到門檻的一半以上：中位數落在哪邊是運氣。
  if (low <= max && high > max && high - low > max / 2 && values.length > 1) {
    return PerfResult(
      title,
      PerfVerdict.void_,
      'too scattered to tell: $shown',
    );
  }
  final ok = below ? middle < max : middle <= max;
  return PerfResult(title, ok ? PerfVerdict.pass : PerfVerdict.fail, shown);
}

/// 記憶體的增加：最後五次的中位數減最前面五次的，一次垃圾回收不會左右結果。
double memoryGrowth(List<double> megabytes) {
  final n = math.min(5, megabytes.length ~/ 2);
  return median(megabytes.sublist(megabytes.length - n)) -
      median(megabytes.sublist(0, n));
}

PerfResult _judgeMemory(PerfSample memory) {
  final songs = memory['songs']! as int;
  final silent = memory['silent']! as int;
  final title = '$songs songs in a row: memory growth';
  if (silent > 0) {
    return PerfResult(
      title,
      PerfVerdict.fail,
      '$silent of $songs songs never played',
    );
  }
  if (memory['drawn'] != true) {
    return PerfResult(
      title,
      PerfVerdict.void_,
      'the window was not being drawn (covered, or the display is off)',
    );
  }
  final values = [
    for (final v in memory['megabytes']! as List) (v as num).toDouble(),
  ];
  final growth = memoryGrowth(values);
  return PerfResult(
    title,
    growth <= PerfLimits.memoryGrowth ? PerfVerdict.pass : PerfVerdict.fail,
    '${_n(growth)} MB (${_n(values.first)} → ${_n(values.last)}), '
    'limit ${_n(PerfLimits.memoryGrowth)} MB',
  );
}

double median(List<double> values) {
  final sorted = [...values]..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

String _n(double v) => v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1);

/// 全部過是 0，有一項不過是 1；沒有不過、但有的不算是 2。
int perfExitCode(List<PerfResult> results) {
  if (results.any((r) => r.verdict == PerfVerdict.fail)) return 1;
  if (results.isEmpty || results.any((r) => r.verdict == PerfVerdict.void_)) {
    return 2;
  }
  return 0;
}

/// [pid] 累計用掉的 GPU 時間（奈秒）：`ioreg -r -c AGXDeviceUserClient -l -w0`
/// 的 `AppUsage`，每個 client 一段、以 `+-o` 開頭。
int gpuNanoseconds(String ioreg, int pid) {
  final time = RegExp(r'"accumulatedGPUTime"=(\d+)');
  var total = 0;
  for (final client in ioreg.split('+-o ')) {
    if (!client.contains('"pid $pid,')) continue;
    for (final line in client.split('\n')) {
      if (!line.contains('"AppUsage"')) continue;
      for (final match in time.allMatches(line)) {
        total += int.parse(match[1]!);
      }
    }
  }
  return total;
}
