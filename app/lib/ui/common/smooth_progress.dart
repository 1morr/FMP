import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/playback/playback.dart';

/// 播放器一秒只回報五次位置，直接畫就是一格一格跳。這裡在兩次回報之間照時間
/// 往前推，剛好移動一個實體像素才重畫一次：長歌一秒畫不到一次，短歌最多 30 次。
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
  final _since = Stopwatch();
  Duration _anchor = Duration.zero;
  PlaybackState? _state;
  Timer? _timer;
  int _period = 0;

  bool _listening = false;

  Duration get _now => _anchor + _since.elapsed;

  void _take(PlaybackState? s) {
    final old = _state;
    _state = s;
    if (s == null) return;
    final running = s.status == PlaybackStatus.playing;
    final jumped =
        old?.track.ref != s.track.ref ||
        (_now - s.position).inMilliseconds.abs() > 300;
    if (jumped || !running || !_since.isRunning) {
      _anchor = s.position;
      _since
        ..reset()
        ..stop();
      if (running) _since.start();
    }
    _show();
    _schedule();
  }

  void _show() {
    final total = _state?.effectiveDuration?.inMicroseconds ?? 0;
    _value.value = total <= 0
        ? 0
        : (_now.inMicroseconds / total).clamp(0.0, 1.0);
  }

  void _schedule() {
    final total = _state?.effectiveDuration?.inMilliseconds ?? 0;
    final on =
        _since.isRunning && total > 0 && TickerMode.valuesOf(context).enabled;
    final period = !on
        ? 0
        : (total /
                  math.max(
                    1,
                    widget.width * MediaQuery.devicePixelRatioOf(context),
                  ))
              .round()
              .clamp(33, 1000);
    if (period == _period) return;
    _period = period;
    _timer?.cancel();
    _timer = on
        ? Timer.periodic(Duration(milliseconds: period), (_) => _show())
        : null;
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
    _timer?.cancel();
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);
}
