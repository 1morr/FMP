import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/playback/volume.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 音量的浮層對齊的那一塊（播放列）：浮層的右緣對齊它的右緣，浮在它上面。喇叭鈕
/// 要在它裡面。
class VolumeEdge extends SingleChildRenderObjectWidget {
  const VolumeEdge({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderVolumeEdge();
}

class _RenderVolumeEdge extends RenderProxyBox {
  /// 浮層排版時還不能直接讀別人的 [size]。
  Size _laidOut = Size.zero;

  @override
  void performLayout() {
    super.performLayout();
    _laidOut = size;
  }
}

/// 播放頁裡喇叭那一列：最左邊是 [leading]，喇叭在最右邊，滑桿在兩者之間往左展開
/// （決定 0178）。滑桿的位置一直留著，[leading] 再長也不會用到，打開時什麼都不動。
class VolumeRow extends StatelessWidget {
  const VolumeRow({super.key, required this.leading});

  final Widget leading;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Row(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.max(
              0,
              box.maxWidth -
                  VolumeButton.size -
                  VolumeButton._shortest -
                  2 * VolumeButton.gap,
            ),
          ),
          child: leading,
        ),
        const Expanded(child: VolumeButton._inline()),
      ],
    ),
  );
}

/// 桌面的喇叭鈕（決定 0149）：滑鼠移上去或鍵盤選到時出現滑桿，點一下靜音、再點回到
/// 原本的音量；滾輪、鍵盤的 ↑／↓ 也能調。拖動中移出去不會收掉。滑桿在播放列上浮在
/// 上方，在播放頁（[VolumeRow]）往左展開。
class VolumeButton extends ConsumerStatefulWidget {
  const VolumeButton({super.key}) : _beside = false;

  const VolumeButton._inline() : _beside = true;

  /// 滑桿在喇叭左邊，不浮起來。
  final bool _beside;

  /// 看得到的圓底，也是點擊區。
  static const size = 32.0;

  /// 浮層的大小，與滑桿兩端留的空。
  static const panel = Size(144, 36);
  static const _ends = FmpSpace.s4;

  /// 滑桿多長；播放頁的左欄很窄時縮短，最短 [_shortest]。
  static final _length = panel.width - 2 * _ends;
  static const _shortest = 56.0;

  /// 浮層離 [VolumeEdge] 的上緣，與離視窗邊緣至少多遠；播放頁裡是滑桿離兩邊多遠。
  static const gap = FmpSpace.s2;

  @override
  ConsumerState<VolumeButton> createState() => _VolumeButtonState();
}

class _VolumeButtonState extends ConsumerState<VolumeButton>
    with SingleTickerProviderStateMixin {
  final _portal = OverlayPortalController();
  late final _motion = AnimationController(
    vsync: this,
    duration: FmpMotion.fast,
    animationBehavior: AnimationBehavior.preserve,
  );

  bool _hovered = false;
  bool _focused = false;

  /// 開始拖的時候在哪裡；沒在拖是 null。
  double? _dragFrom;
  bool _open = false;
  Timer? _leaving;

  /// 滑鼠從喇叭移到滑桿的路上、手抖出去一下都不收。
  static const _patience = Duration(milliseconds: 160);

  /// ↑／↓ 一次調多少。
  static const _step = .05;

  VolumeSetting get _volume => ref.read(volumeProvider.notifier);

  @override
  void dispose() {
    _leaving?.cancel();
    _motion.dispose();
    super.dispose();
  }

  /// [VolumeEdge] 在浮層座標裡的框。
  Rect? _edgeRect() {
    RenderObject? at = context.findRenderObject();
    while (at != null && at is! _RenderVolumeEdge) {
      at = at.parent;
    }
    if (at is! _RenderVolumeEdge) return null;
    return MatrixUtils.transformRect(
      at.getTransformTo(Overlay.of(context).context.findRenderObject()),
      Offset.zero & at._laidOut,
    );
  }

  void _hover(bool value) {
    _hovered = value;
    _update();
  }

  void _update() {
    _leaving?.cancel();
    if (_hovered || _focused || _dragFrom != null) return _show(true);
    _leaving = Timer(_patience, () => _show(false));
  }

  void _show(bool open) {
    if (!mounted || open == _open) return;
    setState(() => _open = open);
    if (open) {
      if (!widget._beside) _portal.show();
      _motion.forward();
    } else {
      _motion.reverse().whenCompleteOrCancel(() {
        if (mounted && !_open && !widget._beside) _portal.hide();
      });
    }
  }

  /// 一格滾輪大約 5%，觸控板跟著手指走。音量以 1% 為單位，慢慢滑時一次不到
  /// 1%，零頭留給下一次。
  void _scroll(double up) {
    final by = _scrolled + (up * .0012).clamp(-_step, _step);
    final whole = (by * 100).truncateToDouble() / 100;
    _scrolled = by - whole;
    if (whole != 0) unawaited(_volume.changeBy(whole));
  }

  double _scrolled = 0;

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => _step,
      LogicalKeyboardKey.arrowDown => -_step,
      _ => null,
    };
    if (by == null) return KeyEventResult.ignored;
    if (event is! KeyUpEvent) unawaited(_volume.changeBy(by));
    return KeyEventResult.handled;
  }

  Widget _reach(Widget child) => MouseRegion(
    onEnter: (_) => _hover(true),
    onExit: (_) => _hover(false),
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerSignal: (event) {
        if (event is! PointerScrollEvent) return;
        GestureBinding.instance.pointerSignalResolver.register(
          event,
          (event) => _scroll(-(event as PointerScrollEvent).scrollDelta.dy),
        );
      },
      onPointerPanZoomUpdate: (event) => _scroll(event.panDelta.dy),
      child: child,
    ),
  );

  Widget _slider() => VolumeSlider(
    onStart: () {
      _dragFrom = ref.read(volumeProvider).level;
      _update();
    },
    onChanged: (level) => unawaited(_volume.setLevel(level, before: _dragFrom)),
    onEnd: () {
      _dragFrom = null;
      _update();
    },
  );

  /// 出現時走完最後一小段到定位；減少動態效果時不移動。
  Widget _arriving(Offset from, Widget child) => AnimatedBuilder(
    animation: _motion,
    builder: (context, child) => Transform.translate(
      offset: FmpMotion.reduced(context)
          ? Offset.zero
          : from * (1 - FmpMotion.outCurve.transform(_motion.value)),
      child: child,
    ),
    child: child,
  );

  Widget _besideButton(Widget button) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      Flexible(
        child: AnimatedBuilder(
          animation: _motion,
          builder: (context, slider) =>
              _motion.isDismissed ? const SizedBox.shrink() : slider!,
          child: Padding(
            padding: const EdgeInsets.only(left: VolumeButton.gap),
            child: IgnorePointer(
              ignoring: !_open,
              // 滑桿到喇叭之間的空隙也算在感應範圍裡，滑鼠往左移不會斷。
              child: _reach(
                Container(
                  width: VolumeButton._length + VolumeButton.gap,
                  height: VolumeButton.size,
                  padding: const EdgeInsets.only(right: VolumeButton.gap),
                  child: _arriving(
                    const Offset(6, 0),
                    FadeTransition(opacity: _motion, child: _slider()),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      _reach(button),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final t = context.t.nowPlaying;
    final volume = ref.watch(volumeProvider);
    String percent(double v) => '${(v.clamp(0, 1) * 100).round()}%';
    final icon = volume.shown == 0
        ? FmpIcons.volumeMuted
        : volume.shown < .5
        ? FmpIcons.volumeLow
        : FmpIcons.volumeHigh;
    final button = Semantics(
      container: true,
      label: t.volume,
      value: percent(volume.shown),
      increasedValue: percent(volume.shown + _step),
      decreasedValue: percent(volume.shown - _step),
      onIncrease: () => unawaited(_volume.changeBy(_step)),
      onDecrease: () => unawaited(_volume.changeBy(-_step)),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: _onKey,
        onFocusChange: (value) {
          _focused = value;
          _update();
        },
        child: ShellButton(
          key: const Key('volume-button'),
          label: volume.muted ? t.unmute : t.mute,
          focusRadius: 999,
          onTap: () => unawaited(_volume.toggleMute()),
          builder: (context, _) {
            final colors = context.fmpColors;
            return AnimatedContainer(
              duration: FmpMotion.fast,
              width: VolumeButton.size,
              height: VolumeButton.size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.glassPress.withValues(
                  alpha: _open ? colors.glassPress.a / 2 : 0,
                ),
                shape: BoxShape.circle,
              ),
              child: FmpIcon(icon, size: 19, color: colors.glassInk),
            );
          },
        ),
      ),
    );
    if (widget._beside) return _besideButton(button);
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: (context, info) {
        final button = MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        );
        final edge = _edgeRect() ?? button;
        final Size(:width, :height) = VolumeButton.panel;
        final top = edge.top - VolumeButton.gap - height;
        return Positioned(
          left: (edge.right - width).clamp(
            VolumeButton.gap,
            math.max(
              VolumeButton.gap,
              info.overlaySize.width - width - VolumeButton.gap,
            ),
          ),
          top: top,
          width: width,
          // 浮層到喇叭之間的空隙也算在感應範圍裡，滑鼠往上移不會斷。
          height: button.top - top,
          child: IgnorePointer(
            ignoring: !_open,
            child: _reach(
              Align(
                alignment: Alignment.topCenter,
                child: _arriving(
                  const Offset(0, 6),
                  GlassFade(
                    opacity: _motion,
                    child: Glass(
                      variant: GlassVariant.thick,
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: VolumeButton._ends,
                          ),
                          child: _slider(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: _reach(button),
    );
  }
}

/// 音量的滑桿：沒有圓點，滑鼠在上面或拖動時變粗，和播放頁的進度條一樣。按下
/// 就跳到那裡，整塊的高都抓得到。
class VolumeSlider extends ConsumerStatefulWidget {
  const VolumeSlider({
    super.key,
    required this.onStart,
    required this.onChanged,
    required this.onEnd,
  });

  final VoidCallback onStart;
  final ValueChanged<double> onChanged;
  final VoidCallback onEnd;

  @override
  ConsumerState<VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends ConsumerState<VolumeSlider> {
  bool _hovered = false;
  bool _dragging = false;

  void _to(Offset local) => widget.onChanged(local.dx / context.size!.width);

  void _end() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    widget.onEnd();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        key: const Key('volume-slider'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onPanDown: (details) {
          setState(() => _dragging = true);
          widget.onStart();
          _to(details.localPosition);
        },
        onPanUpdate: (details) => _to(details.localPosition),
        onPanEnd: (_) => _end(),
        onPanCancel: _end,
        child: PreservedTweenBuilder<double>(
          value: _hovered || _dragging ? 8 : 5,
          lerp: (a, b, t) => a + (b - a) * t,
          duration: FmpMotion.fast,
          builder: (context, thickness, _) => CustomPaint(
            size: Size.infinite,
            painter: _TrackPainter(
              level: ref.watch(volumeProvider.select((v) => v.shown)),
              thickness: thickness,
              track: colors.glassInk.withValues(alpha: .22),
              filled: colors.glassInk,
            ),
          ),
        ),
      ),
    );
  }
}

class _TrackPainter extends CustomPainter {
  const _TrackPainter({
    required this.level,
    required this.thickness,
    required this.track,
    required this.filled,
  });

  final double level;
  final double thickness;
  final Color track;
  final Color filled;

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: size.width,
      height: thickness,
    );
    canvas
      ..save()
      ..clipRRect(
        RRect.fromRectAndRadius(whole, Radius.circular(thickness / 2)),
      )
      ..drawRect(whole, Paint()..color = track)
      ..drawRect(
        Rect.fromLTWH(whole.left, whole.top, whole.width * level, whole.height),
        Paint()..color = filled,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.level != level ||
      old.thickness != thickness ||
      old.track != track ||
      old.filled != filled;
}
