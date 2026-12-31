/// 一項檢查的結果。
enum PerfVerdict {
  pass('ok'),
  fail('FAIL'),

  /// 這次不算：視窗沒有畫面、數字讀不到，或散得看不出過不過。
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

const _older = 'the app was built by an older perf tool';

/// 用 `--app` 量舊版建的 App 時，送回來的少了現在判斷要的欄位。
bool _isOlder(PerfSample sample) => [
  'states',
  'tracks',
  'moved',
  if (sample['name']
      case 'queue_scroll' || 'playlist_scroll' || 'home_scroll') ...[
    'wheel',
    'scrolled',
  ],
].any((field) => sample[field] == null);

/// 量這一筆時沒有做到該做的事就說哪裡不對，對的是 null。沒在播、沒在捲時格數與
/// CPU 都變低，光看數字反而最漂亮。
///
/// `states` 是整段依序經過的播放狀態，`tracks` 是經過幾首，`moved` 是位置往前幾
/// 毫秒。捲動的再加 `wheel`（滾輪要它捲多遠）與 `scrolled`（清單真的走了多遠）。
String? sampleProblem(PerfSample sample) {
  if (_isOlder(sample)) return _older;
  final states = sample['states']! as List;
  final moved = sample['moved']! as num;
  final paused = pausedSegments.contains(sample['name']);
  final wanted = paused ? 'paused' : 'playing';
  if (states.length != 1 || states.single != wanted) {
    return 'playback went ${states.join(' → ')}, it has to stay $wanted';
  }
  if (sample['tracks'] != 1) return 'playback went to another track';
  final millis = (sample['seconds']! as num) * 1000;
  // 位置一秒回報 5 次，頭尾各可能差一次。
  final ok = paused ? moved.abs() < 100 : moved >= millis - 400;
  if (!ok) {
    return 'the position moved ${moved.round()} ms in ${millis.round()} ms '
        'while $wanted';
  }
  if (sample['name']
      case 'queue_scroll' || 'playlist_scroll' || 'home_scroll') {
    final wheel = sample['wheel']! as num;
    final scrolled = sample['scrolled']! as num;
    if (wheel <= 0 || scrolled < wheel / 2) {
      return 'the list moved ${scrolled.round()} of ${wheel.round()} pixels';
    }
  }
  return null;
}

/// 決定 0134、0144 與 0157 的門檻。CPU 與 GPU 是百分比，一個 CPU 核心算 100。
abstract final class PerfLimits {
  static const homeCpu = 12.0;
  static const playerCpu = 18.0;
  static const pausedCpu = 12.0;

  /// 首頁放歌時一秒最多畫幾格：等化器 12 格加上進度條。CPU 的數字跟著螢幕的
  /// 更新率走，60 Hz 時裝飾性動畫每格都重畫也可能壓在 12% 以下，格數看得出來。
  static const homeFps = 30.0;

  /// 3 小時的長片一秒畫不到幾格。只剩進度條在動的畫面才算數，不然是 `VOID`。
  static const longTrackFps = 2.0;
  static const slowScrollFrames = 0;

  /// 換完 300 首後，回收過的 heap、malloc 與圖形加起來最多多幾 MB。正常是幾 MB，
  /// 每首漏 200 KB 是 60 MB，30 在兩者中間。視窗畫布的張數不在這個差裡：頭尾都等
  /// 到只剩一張才讀（docs/evidence/issue-18）。
  static const memoryGrowth = 30.0;

  /// 實體記憶體最多多幾 MB：寬的後備，抓直接向系統要頁、不經過上面三塊的。它本來
  /// 就會跳（量到最多 45），所以比正常的跳動寬；剛好往下跳時，60 MB 的漏也可能放過
  /// （docs/evidence/issue-18）。
  static const physicalGrowth = 55.0;
  static const fullScreenScrollGpu = 30.0;

  /// 首頁捲動的 GPU 要量幾次才判（決定 0157）。
  static const fullScreenScrollTimes = 3;
  static const fullScreenPlayerGpu = 10.0;
}

/// 視窗夠不夠格當「2560×1440 @2x 全螢幕」：高度少掉選單列那一條。
bool isFullScreen5K(num width, num height, num scale) =>
    width >= 2560 && height >= 1320 && scale == 2;

/// 把一次量測換成每項的結果。只列量到的段落。[fullScreen] 時只判 GPU：其他門檻是
/// 一般視窗的（決定 0134、0144）。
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
    int times = 1,
  }) {
    final own = of(segment);
    if (own.isEmpty) return;
    results.add(
      _judge(
        title,
        own,
        key: key,
        max: max,
        unit: unit,
        below: below,
        times: times,
      ),
    );
  }

  if (fullScreen) {
    limit(
      'full screen, scrolling home: GPU',
      'home_scroll',
      'gpu',
      PerfLimits.fullScreenScrollGpu,
      times: PerfLimits.fullScreenScrollTimes,
    );
    limit(
      'full screen, player page playing: GPU',
      'player_playing',
      'gpu',
      PerfLimits.fullScreenPlayerGpu,
    );
    return results;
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
  limit(
    'scrolling a playlist of 1,000: frames over 16.7 ms',
    'playlist_scroll',
    'slow',
    PerfLimits.slowScrollFrames.toDouble(),
    unit: '',
  );
  if (memory != null) results.add(_judgeMemory(memory));
  return results;
}

/// 這一筆的 [key] 讀不讀得到。該在播的段落一定有畫面在動，CPU 與 GPU 也一定用掉
/// 一點：一格都沒有、零或負的是沒讀到，拿去比只會更容易過。
bool _unread(PerfSample sample, String key) {
  final (value, fps) = (sample[key], sample['fps']);
  if (value is! num || !value.isFinite || fps is! num) return true;
  if (value < 0 || (value == 0 && (key == 'cpu' || key == 'gpu'))) return true;
  return fps <= 0 && !pausedSegments.contains(sample['name']);
}

/// 一項的幾次合成一個結果。中位數只在每一次都算數時才拿來比，不會丟掉壞的那次、
/// 用剩下的算。有畫面而沒在播、沒在捲的只要一次，整項 `FAIL`，不管別次怎樣；再來
/// 有一次沒有畫面或讀不到，整項 `VOID`；不到 [times] 次，或數字太散（有東西在
/// 干擾），整項 `VOID`。
PerfResult _judge(
  String title,
  List<PerfSample> samples, {
  required String key,
  required double max,
  required String unit,
  required bool below,
  required int times,
}) {
  // 音源是本機的：播不下去是播放壞了，不是環境，所以是不過，不是不算。沒有畫面的
  // 那次本來就捲不動，不拿它判不過。
  final problems = [
    for (final s in samples)
      if (s['drawn'] == true && !_isOlder(s)) ?sampleProblem(s),
  ];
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
  // 量的是進度條：畫面上還有別的在動，多出來的格數不是它的。
  final moving = {for (final s in samples) ...?(s['alsoMoving'] as List?)};
  if (moving.isNotEmpty) {
    return PerfResult(
      title,
      PerfVerdict.void_,
      'something else was moving on the page: ${moving.join(', ')}',
    );
  }
  if (samples.any((s) => _unread(s, key))) {
    return PerfResult(title, PerfVerdict.void_, 'it could not be read');
  }
  final values = [for (final s in samples) (s[key]! as num).toDouble()]..sort();
  final middle = median(values);
  final low = values.first;
  final high = values.last;
  final limit = below ? 'under' : 'limit';
  final shown =
      '${_n(middle)}$unit (${_n(low)}–${_n(high)}, n=${values.length}), '
      '$limit ${_n(max)}$unit';
  if (samples.any(_isOlder)) {
    return PerfResult(title, PerfVerdict.void_, '$_older: $shown');
  }
  if (samples.length < times) {
    return PerfResult(
      title,
      PerfVerdict.void_,
      'measured only ${samples.length} of $times times: $shown',
    );
  }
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

/// 換完歌還留著的記憶體多了多少：Dart heap、malloc 與圖形三塊，都是回收過垃圾、
/// 只算還沒放掉的（怎麼讀在 `tool/perf/main.dart` 的 `_held`）。實體記憶體連放掉了
/// 還沒還給系統的也算，所以另有一條寬的門檻，只用來抓三塊以外的。
PerfResult _judgeMemory(PerfSample memory) {
  final songs = memory['songs']! as int;
  final title = '$songs songs in a row: memory growth';
  if (memory['drawn'] != true) {
    return PerfResult(
      title,
      PerfVerdict.void_,
      'the window was not being drawn (covered, or the display is off)',
    );
  }
  final (before, after) = (memory['before'], memory['after']);
  if (before is! Map ||
      after is! Map ||
      before['canvases'] == null ||
      after['canvases'] == null ||
      memory['played'] == null) {
    return PerfResult(title, PerfVerdict.void_, _older);
  }
  final played = memory['played']! as int;
  if (played < songs) {
    return PerfResult(
      title,
      PerfVerdict.fail,
      'song ${played + 1} of $songs never played',
    );
  }
  const parts = ['heap', 'malloc', 'graphics', 'physical'];
  bool read(Object? value) => value is num && value.isFinite && value > 0;
  if (parts.any((part) => !read(before[part]) || !read(after[part]))) {
    return PerfResult(title, PerfVerdict.void_, 'it could not be read');
  }
  // 一張 15 MB：頭尾的張數不同，差出來的就不是換歌留下的。
  final canvases = (before['canvases'], after['canvases']);
  if (canvases != (1, 1)) {
    return PerfResult(
      title,
      PerfVerdict.void_,
      'read with ${canvases.$1} and ${canvases.$2} window canvases, '
      'it has to be 1 and 1',
    );
  }
  final [heap, malloc, graphics, physical] = [
    for (final part in parts) (after[part] as num) - (before[part] as num),
  ];
  // 判的就是印出來的那個數字：往上進到 0.1，超過門檻一點點也看得出來。
  double shown(num value) => (value * 10 - 1e-6).ceil() / 10;
  final growth = shown(heap + malloc + graphics);
  final pages = shown(physical);
  final ok =
      growth <= PerfLimits.memoryGrowth && pages <= PerfLimits.physicalGrowth;
  return PerfResult(
    title,
    ok ? PerfVerdict.pass : PerfVerdict.fail,
    '${_n(growth)} MB (Dart ${_n(heap)}, malloc ${_n(malloc)}, '
    'graphics ${_n(graphics)}), limit ${_n(PerfLimits.memoryGrowth)} MB; '
    'physical memory ${_n(pages)} MB, limit ${_n(PerfLimits.physicalGrowth)} MB',
  );
}

double median(List<double> values) {
  final sorted = [...values]..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

String _n(num v) => v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1);

/// 全部過是 0，有一項不過是 1；沒有不過、但有的不算是 2。
int perfExitCode(List<PerfResult> results) {
  if (results.any((r) => r.verdict == PerfVerdict.fail)) return 1;
  if (results.isEmpty || results.any((r) => r.verdict == PerfVerdict.void_)) {
    return 2;
  }
  return 0;
}

/// [pid] 累計用掉的 GPU 時間（奈秒）：`ioreg -r -c AGXDeviceUserClient -l -w0`
/// 的 `AppUsage`，每個 client 一段、以 `+-o` 開頭。沒有這個行程的數字是 null。
int? gpuNanoseconds(String ioreg, int pid) {
  final time = RegExp(r'"accumulatedGPUTime"=(\d+)');
  int? total;
  for (final client in ioreg.split('+-o ')) {
    if (!client.contains('"pid $pid,')) continue;
    for (final line in client.split('\n')) {
      if (!line.contains('"AppUsage"')) continue;
      for (final match in time.allMatches(line)) {
        total = (total ?? 0) + int.parse(match[1]!);
      }
    }
  }
  return total;
}
