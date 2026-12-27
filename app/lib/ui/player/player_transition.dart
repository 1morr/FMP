import 'package:fmp/app/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/cover.dart';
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

/// 過場中會飛的封面：播放列的小封面與播放頁的大封面是同一張。飛的時候兩邊原本
/// 的先藏起來，位置留著。
class FlyingCover extends StatefulWidget {
  const FlyingCover({super.key, required this.inPlayer, required this.child});

  final bool inPlayer;
  final Widget child;

  static final _mounted = <_FlyingCoverState>[];
  static final _flying = ValueNotifier(false);

  /// 那一邊的封面現在的框；不在畫面上（例如手機停在佇列那一頁）是 null。
  static Rect? _rect({required bool inPlayer, required Size screen}) {
    for (final state in _mounted.reversed) {
      if (state.widget.inPlayer != inPlayer) continue;
      final box = state.context.findRenderObject();
      if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      return (Offset.zero & screen).contains(rect.center) ? rect : null;
    }
    return null;
  }

  @override
  State<FlyingCover> createState() => _FlyingCoverState();
}

class _FlyingCoverState extends State<FlyingCover> {
  @override
  void initState() {
    super.initState();
    FlyingCover._mounted.add(this);
  }

  @override
  void activate() {
    super.activate();
    FlyingCover._mounted.add(this);
  }

  @override
  void deactivate() {
    FlyingCover._mounted.remove(this);
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: FlyingCover._flying,
    builder: (context, flying, child) =>
        Opacity(opacity: flying ? 0 : 1, child: child),
    child: widget.child,
  );
}

/// 播放頁裡，過場走到哪裡（0 是膠囊、1 是全螢幕）。
class RevealProgress extends InheritedWidget {
  const RevealProgress({
    super.key,
    required this.progress,
    required super.child,
  });
  final Animation<double> progress;
  static Animation<double> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RevealProgress>()?.progress ??
      kAlwaysCompleteAnimation;
  @override
  bool updateShouldNotify(RevealProgress old) => old.progress != progress;
}

/// 播放頁打開與收起的過場（根目錄 `DESIGN.md` 第 8 節）：從播放列的膠囊長大到
/// 全螢幕，封面在兩邊之間飛；減少動態效果時淡入淡出。
class PlayerReveal extends StatefulWidget {
  const PlayerReveal({super.key, required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  /// 外框離膠囊剩這麼多時開始淡：收到膠囊大小時色場已經完全透明，底下的玻璃
  /// 早就看得到，不會到最後一格才從有顏色跳成玻璃。
  static const fadeFrom = .4;
  static const fadeKey = Key('player-reveal-fade');

  @override
  State<PlayerReveal> createState() => _PlayerRevealState();
}

class _PlayerRevealState extends State<PlayerReveal> {
  late CurvedAnimation _progress = _curved();

  CurvedAnimation _curved() => CurvedAnimation(
    parent: widget.animation,
    curve: FmpMotion.morphCurve,
    reverseCurve: FmpMotion.morphCurve.flipped,
  );

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_land);
  }

  /// 過場走完的那一格，飛的封面不畫了，原本的要在同一格出現；等到下一格才放
  /// 出來會閃一下。動畫在排版之前更新，這裡可以直接換。
  void _land(AnimationStatus status) {
    if (!status.isAnimating) FlyingCover._flying.value = false;
  }

  @override
  void didUpdateWidget(PlayerReveal old) {
    super.didUpdateWidget(old);
    if (old.animation == widget.animation) return;
    old.animation.removeStatusListener(_land);
    widget.animation.addStatusListener(_land);
    _progress.dispose();
    _progress = _curved();
  }

  void _setFlying(bool value) {
    if (FlyingCover._flying.value == value) return;
    // 正在排版，等這一格畫完再換。
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => FlyingCover._flying.value = value && mounted,
    );
  }

  Widget _flight(BuildContext context, Widget? _) {
    final t = _progress.value;
    final screen = MediaQuery.sizeOf(context);
    final moving = widget.animation.isAnimating && t > 0 && t < 1;
    final from = moving
        ? FlyingCover._rect(inPlayer: false, screen: screen)
        : null;
    final to = moving
        ? FlyingCover._rect(inPlayer: true, screen: screen)
        : null;
    _setFlying(from != null && to != null);
    if (from == null || to == null) return const SizedBox.shrink();
    return Stack(
      children: [
        Positioned.fromRect(
          rect: Rect.lerp(from, to, t)!,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10 + 4 * t),
            child: FittedBox(
              child: Consumer(
                builder: (context, ref, _) {
                  final track = ref.watch(
                    playbackProvider.select((s) => s?.track),
                  );
                  return Cover(
                    url: track?.largestCoverUrl,
                    previewUrl: track?.coverUrl,
                    size: to.width,
                    radius: 0,
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_land);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => FlyingCover._flying.value = false,
    );
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (FmpMotion.reduced(context)) {
      return FadeTransition(opacity: widget.animation, child: widget.child);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(
          key: const Key('player-reveal'),
          clipper: _RevealClipper(_progress),
          child: FadeTransition(
            key: PlayerReveal.fadeKey,
            opacity: _progress.drive(
              CurveTween(curve: const Interval(0, PlayerReveal.fadeFrom)),
            ),
            child: RevealProgress(progress: _progress, child: widget.child),
          ),
        ),
        IgnorePointer(
          child: AnimatedBuilder(animation: _progress, builder: _flight),
        ),
      ],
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
