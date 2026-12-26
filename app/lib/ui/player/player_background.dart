import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/player/ambient_colors.dart';
import 'package:material_ui/material_ui.dart';

/// 播放頁的背景（根目錄 `DESIGN.md` 5.2）：底色上三個柔邊色團，以 28 與 36 秒
/// 緩慢來回漂移。換曲、切深淺色時顏色漸變過去。系統開「減少動態效果」時色團
/// 停在原位。
class PlayerBackground extends StatefulWidget {
  const PlayerBackground({super.key, required this.colors});

  final AmbientColors colors;

  @override
  State<PlayerBackground> createState() => _PlayerBackgroundState();
}

class _PlayerBackgroundState extends State<PlayerBackground>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _time = ValueNotifier<double>(0);

  /// 上次停下時的秒數：動畫停了再開時從這裡接著漂。
  double _offset = 0;

  void _tick(Duration elapsed) =>
      _time.value = _offset + elapsed.inMicroseconds / 1e6;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate = !FmpMotion.reduced(context);
    if (animate && !_ticker.isActive) {
      _ticker.start();
    } else if (!animate && _ticker.isActive) {
      _offset = _time.value;
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: PreservedTweenBuilder<AmbientColors>(
      value: widget.colors,
      lerp: AmbientColors.lerp,
      builder: (context, colors, _) => CustomPaint(
        painter: _AmbientPainter(colors, _time),
        child: const SizedBox.expand(),
      ),
    ),
  );
}

/// 一個色團：位置與大小是畫面的比例，period 是單程幾秒，reverse 的從另一頭
/// 開始漂。
typedef _Blob = ({Rect at, double opacity, double period, bool reverse});

const _blobs = <_Blob>[
  (
    at: Rect.fromLTWH(-.30, .38, .95, 1.20),
    opacity: .8,
    period: 28,
    reverse: false,
  ),
  (
    at: Rect.fromLTWH(.58, -.50, .80, 1.10),
    opacity: .5,
    period: 36,
    reverse: true,
  ),
  (
    at: Rect.fromLTWH(.40, .60, .90, .90),
    opacity: .55,
    period: 28,
    reverse: false,
  ),
];

/// 漂移的兩端：位移是色團自己寬高的比例。
const _driftFrom = Offset(-.04, -.03);
const _driftTo = Offset(.06, .05);

class _AmbientPainter extends CustomPainter {
  _AmbientPainter(this.colors, this.time) : super(repaint: time);

  final AmbientColors colors;
  final ValueNotifier<double> time;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas
      ..save()
      ..clipRect(bounds)
      ..drawRect(bounds, Paint()..color = colors.base);
    for (final (i, blob) in _blobs.indexed) {
      final color = colors.blobs[i];
      final width = blob.at.width * size.width;
      final height = blob.at.height * size.height;
      final drift = _drift(blob, time.value);
      canvas
        ..save()
        ..translate(
          blob.at.center.dx * size.width + drift.dx * width,
          blob.at.center.dy * size.height + drift.dy * height,
        )
        ..scale(width / 2, height / 2)
        ..drawCircle(
          Offset.zero,
          1,
          Paint()
            ..shader = ui.Gradient.radial(
              Offset.zero,
              1,
              [
                for (final alpha in const [1.0, .55, 0.0])
                  color.withValues(alpha: blob.opacity * alpha),
              ],
              const [0, .45, 1],
            ),
        )
        ..restore();
    }
    canvas.restore();
  }

  /// [seconds] 時 [blob] 的位移：來回漂，兩端慢、中間快。
  static Offset _drift(_Blob blob, double seconds) {
    final trips = seconds / blob.period;
    var t = trips - trips.floorToDouble();
    if (trips.floor().isOdd != blob.reverse) t = 1 - t;
    return Offset.lerp(
      _driftFrom,
      _driftTo,
      Curves.easeInOut.transform(math.min(1, t)),
    )!;
  }

  @override
  bool shouldRepaint(_AmbientPainter old) =>
      old.colors != colors || old.time != time;
}
