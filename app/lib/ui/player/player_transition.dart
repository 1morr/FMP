import 'package:fmp/app/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

/// 播放列的膠囊（桌面的播放列、手機的迷你播放器）：播放頁從 [child] 的框長大
/// 到全螢幕、收起時縮回去（[PlayerReveal]）。
class PlayerCapsule extends StatefulWidget {
  const PlayerCapsule({super.key, required this.child});

  final Widget child;

  /// 畫面上的膠囊。跨過手機與桌面的寬度時，舊的還在淡出，後來的才是目前的。
  static final _mounted = <_PlayerCapsuleState>[];

  /// 膠囊現在在畫面上的框（全域座標）；沒有膠囊時是 null。
  static Rect? get rect {
    if (_mounted.isEmpty) return null;
    final box = _mounted.last.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  State<PlayerCapsule> createState() => _PlayerCapsuleState();
}

class _PlayerCapsuleState extends State<PlayerCapsule> {
  @override
  void initState() {
    super.initState();
    PlayerCapsule._mounted.add(this);
  }

  // 搬位置時先 deactivate 再 activate；拆掉的不能再量。
  @override
  void activate() {
    super.activate();
    PlayerCapsule._mounted.add(this);
  }

  @override
  void deactivate() {
    PlayerCapsule._mounted.remove(this);
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 播放頁打開與收起的過場（根目錄 `DESIGN.md` 第 8 節）：從播放列的膠囊長大到
/// 全螢幕；減少動態效果時淡入淡出。
class PlayerReveal extends StatelessWidget {
  const PlayerReveal({super.key, required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (FmpMotion.reduced(context)) {
      return FadeTransition(opacity: animation, child: child);
    }
    return ClipRRect(
      key: const Key('player-reveal'),
      clipper: _RevealClipper(
        CurvedAnimation(
          parent: animation,
          curve: FmpMotion.morphCurve,
          reverseCurve: FmpMotion.morphCurve.flipped,
        ),
      ),
      child: child,
    );
  }
}

class _RevealClipper extends CustomClipper<RRect> {
  _RevealClipper(this.progress) : super(reclip: progress);

  final Animation<double> progress;

  @override
  RRect getClip(Size size) {
    final screen = RRect.fromRectAndRadius(Offset.zero & size, Radius.zero);
    if (progress.value >= 1) return screen;
    // 每一幀都重新量：開著播放頁時視窗可能調過大小。膠囊已經收走（播完了）時
    // 縮到底邊中間。
    final capsule =
        PlayerCapsule.rect ??
        Rect.fromCenter(
          center: Offset(size.width / 2, size.height),
          width: 200,
          height: 56,
        );
    return RRect.lerp(
      RRect.fromRectAndRadius(
        capsule,
        Radius.circular(capsule.shortestSide / 2),
      ),
      screen,
      progress.value,
    )!;
  }

  @override
  bool shouldReclip(_RevealClipper old) => old.progress != progress;
}
