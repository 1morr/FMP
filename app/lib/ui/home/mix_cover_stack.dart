import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/ui/common/cover.dart';

/// 大卡右邊疊著的封面：最上面是第一首，後面兩張往左右各露出一截、壓暗。換一首時最上面
/// 那張往左飛走，後面的往前移，最後面補一張。整個換掉（切換音源）由外面換 key 交叉淡出。
class MixCoverStack extends StatefulWidget {
  const MixCoverStack({
    super.key,
    required this.tracks,
    required this.size,
    required this.shift,
  });

  /// 由上到下，最多三首，不重複。
  final List<Track> tracks;

  /// 封面的邊長，與後面兩張往左右移多少。
  final double size;
  final double shift;

  @override
  State<MixCoverStack> createState() => _MixCoverStackState();
}

/// 在這一疊裡的位置：第幾張，或已經離開。
enum _Slot { top, right, left, behind, gone }

class _Placed {
  _Placed(this.id, this.track, this.slot, {required this.enters});

  final int id;
  Track track;
  _Slot slot;

  /// 從最底下出來，不是一開始就在。
  final bool enters;
}

class _MixCoverStackState extends State<MixCoverStack> {
  var _nextId = 0;
  late final List<_Placed> _placed = [
    for (final (i, track) in widget.tracks.indexed)
      _Placed(_nextId++, track, _Slot.values[i], enters: false),
  ];

  @override
  void didUpdateWidget(MixCoverStack old) {
    super.didUpdateWidget(old);
    final left = [..._placed];
    for (final (i, track) in widget.tracks.indexed) {
      final slot = _Slot.values[i];
      final same = left.where(
        (p) =>
            p.track.ref == track.ref &&
            p.slot != _Slot.gone &&
            p.slot != _Slot.behind,
      );
      if (same.firstOrNull case final placed?) {
        left.remove(placed);
        placed
          ..slot = slot
          ..track = track;
      } else {
        _placed.add(_Placed(_nextId++, track, slot, enters: true));
      }
    }
    for (final placed in left) {
      if (placed.slot == _Slot.top) {
        placed.slot = _Slot.gone;
      } else if (placed.slot != _Slot.gone) {
        placed.slot = _Slot.behind;
      }
    }
  }

  void _settled(_Placed placed) {
    if (placed.slot != _Slot.gone && placed.slot != _Slot.behind) return;
    setState(() => _placed.remove(placed));
  }

  @override
  Widget build(BuildContext context) {
    // 飛走的在最上面，再來照順序；補進來的從最底下出來。
    int depth(_Placed p) => switch (p.slot) {
      _Slot.gone => 0,
      _Slot.top => 1,
      _Slot.right => 2,
      _Slot.left => 3,
      _Slot.behind => 4,
    };
    final byDepth = [..._placed]..sort((a, b) => depth(b) - depth(a));
    return ExcludeSemantics(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final placed in byDepth)
            _StackedCover(
              key: ValueKey(placed.id),
              track: placed.track,
              slot: placed.slot,
              enters: placed.enters,
              size: widget.size,
              shift: widget.shift,
              onSettled: () => _settled(placed),
            ),
        ],
      ),
    );
  }
}

/// 一張封面在某個位置的樣子。
typedef _Look = ({
  double x,
  double turn,
  double scale,
  double dark,
  double opacity,
});

class _StackedCover extends StatefulWidget {
  const _StackedCover({
    super.key,
    required this.track,
    required this.slot,
    required this.enters,
    required this.size,
    required this.shift,
    required this.onSettled,
  });

  final Track track;
  final _Slot slot;
  final bool enters;
  final double size;
  final double shift;
  final VoidCallback onSettled;

  @override
  State<_StackedCover> createState() => _StackedCoverState();
}

class _StackedCoverState extends State<_StackedCover>
    with SingleTickerProviderStateMixin {
  static const _dimmed = .28;
  static const _away = 120.0;

  late final _move =
      AnimationController(
        vsync: this,
        duration: FmpMotion.spring,
        value: widget.enters ? 0 : 1,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onSettled();
      });

  late _Look _from = _lookOf(widget.enters ? _Slot.behind : widget.slot);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_move.value == 0 && !_move.isAnimating) _go();
  }

  @override
  void didUpdateWidget(_StackedCover old) {
    super.didUpdateWidget(old);
    if (old.slot == widget.slot) return;
    _from = _lookAt(_move.value, old.slot);
    _move.value = 0;
    _go();
  }

  void _go() {
    if (!FmpMotion.reduced(context)) {
      _move.forward();
      return;
    }
    // 直接到位；離開的等這一格畫完再拿掉。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _move.value = 1;
    });
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  _Look _lookOf(_Slot slot) => switch (slot) {
    _Slot.top => (x: 0, turn: 0, scale: 1, dark: 0, opacity: 1),
    _Slot.right => (
      x: widget.shift,
      turn: 7,
      scale: .84,
      dark: _dimmed,
      opacity: 1,
    ),
    _Slot.left => (
      x: -widget.shift,
      turn: -7,
      scale: .84,
      dark: _dimmed,
      opacity: 1,
    ),
    _Slot.behind => (x: 0, turn: 0, scale: .7, dark: _dimmed, opacity: 0),
    _Slot.gone => (x: -_away, turn: -14, scale: 1, dark: 0, opacity: 0),
  };

  /// 移動 520 毫秒、淡出 300、變暗 500（樣稿的 notes）。
  _Look _lookAt(double t, _Slot slot) {
    final to = _lookOf(slot);
    double part(double end, Curve curve) =>
        curve.transform(math.min(1, t / end));
    final moved = part(1, FmpMotion.stackCurve);
    final faded = part(300 / 520, Curves.ease);
    final dimmed = part(500 / 520, Curves.ease);
    double mix(double a, double b, double t) => a + (b - a) * t;
    return (
      x: mix(_from.x, to.x, moved),
      turn: mix(_from.turn, to.turn, moved),
      scale: mix(_from.scale, to.scale, moved),
      dark: mix(_from.dark, to.dark, dimmed),
      opacity: mix(_from.opacity, to.opacity, faded),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _move,
    child: Cover(
      url: widget.track.largestCoverUrl,
      previewUrl: widget.track.coverUrl,
      size: widget.size,
      radius: _radius,
    ),
    builder: (context, cover) {
      final look = _lookAt(_move.value, widget.slot);
      return Opacity(
        opacity: look.opacity.clamp(0, 1),
        child: Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..translateByDouble(look.x, 0, 0, 1)
            ..rotateZ(look.turn * math.pi / 180)
            ..scaleByDouble(look.scale, look.scale, 1, 1),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(_radius),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x73000000),
                  offset: Offset(0, 8),
                  blurRadius: 24,
                  spreadRadius: -6,
                ),
              ],
            ),
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(_radius),
                color: Color.fromRGBO(0, 0, 0, look.dark.clamp(0, 1)),
              ),
              child: cover,
            ),
          ),
        ),
      );
    },
  );

  static const _radius = 14.0;
}
