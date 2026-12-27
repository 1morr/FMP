import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/paced_clock.dart';

/// 進度條量過了多久用的碼錶。不用時鐘：系統時間被調整時進度會跳。測試換成假的。
final progressStopwatchProvider = Provider<Stopwatch Function()>(
  (ref) => Stopwatch.new,
);

/// 播放器一秒只回報五次位置，直接畫就是一格一格跳。這裡在兩次回報之間照時間
/// 往前推，值停在整數個實體像素上，走到下一個像素才通知重畫一次：長歌好幾秒才
/// 一次，短歌一秒最多 30 次。播放器的回報只用來對時，不會多畫；走得比 [SharedBeat]
/// 慢時跟著它，和等化器、背景畫在同一格。
class SmoothProgress extends ConsumerStatefulWidget {
  const SmoothProgress({super.key, required this.width, required this.builder});

  /// 進度條多寬（邏輯像素）。
  final double width;
  final Widget Function(BuildContext context, ValueListenable<double> progress)
  builder;

  @override
  ConsumerState<SmoothProgress> createState() => _SmoothProgressState();
}

class _SmoothProgressState extends ConsumerState<SmoothProgress> {
  final _value = ValueNotifier<double>(0);

  /// 從 [_anchor] 開始過了多久；沒在播是 null。
  Stopwatch? _since;
  Duration _anchor = Duration.zero;
  PlaybackState? _state;

  /// 停掉現在的計時；沒在走是 null。
  VoidCallback? _stop;
  int _period = 0;

  bool _listening = false;

  Duration get _now => _anchor + (_since?.elapsed ?? Duration.zero);

  double get _pixels =>
      math.max(1, widget.width * MediaQuery.devicePixelRatioOf(context));

  void _take(PlaybackState? s) {
    final old = _state;
    _state = s;
    if (s == null) return;
    final running = s.status == PlaybackStatus.playing;
    final jumped =
        old?.track.ref != s.track.ref ||
        (_now - s.position).inMilliseconds.abs() > 300;
    if (jumped || !running || _since == null) {
      _anchor = s.position;
      _since = running
          ? (ref.read(progressStopwatchProvider)()..start())
          : null;
    }
    _show();
    _schedule();
  }

  void _show() {
    final total = _state?.effectiveDuration?.inMicroseconds ?? 0;
    final played = total <= 0
        ? 0.0
        : (_now.inMicroseconds / total).clamp(0.0, 1.0);
    final pixels = _pixels;
    _value.value = played == 1 ? 1 : (played * pixels).floor() / pixels;
  }

  void _schedule() {
    final total = _state?.effectiveDuration?.inMilliseconds ?? 0;
    final on =
        _since != null && total > 0 && TickerMode.valuesOf(context).enabled;
    final beat = SharedBeat.period.inMilliseconds;
    final period = !on ? 0 : (total / _pixels).round().clamp(33, beat);
    if (period == _period) return;
    _period = period;
    _stop?.call();
    if (!on) {
      _stop = null;
    } else if (period == beat) {
      SharedBeat.add(_show);
      _stop = () => SharedBeat.remove(_show);
    } else {
      final timer = Timer.periodic(
        Duration(milliseconds: period),
        (_) => _show(),
      );
      _stop = timer.cancel;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_listening) {
      _listening = true;
      ref.listenManual(playbackProvider, (_, s) => _take(s));
      _take(ref.read(playbackProvider));
    }
    _schedule();
  }

  @override
  void didUpdateWidget(SmoothProgress old) {
    super.didUpdateWidget(old);
    _schedule();
  }

  @override
  void dispose() {
    _stop?.call();
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}
