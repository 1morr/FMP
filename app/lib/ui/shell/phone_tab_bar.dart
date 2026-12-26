import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/glass/glass_pill.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

typedef TabPillLens = ({double bend, double width});

/// 拖動導覽的手感，全部在這裡調。
abstract final class TabPillFeel {
  /// 按住多久算拿起膠囊（水平移動超過系統的門檻時不必等）。長：短按更不會
  /// 誤觸；短：拿起得更快。
  static const hold = Duration(milliseconds: 160);

  /// 拿起時比平常寬、高多少（邏輯像素）。
  static const grow = Size(16, 14);

  /// 折射：膠囊最外緣把底下移多遠（bend），與往裡多寬才淡完（width），邏輯
  /// 像素。要彎得明顯一點，把 [lens] 換成 [strongLens]。
  ///
  /// 自己調時守兩條：寬度至少 110。套件的位移在最外緣的斜率約是 70 ÷ 寬度，
  /// 超過 1 取樣就倒折，把白字拉成碎片，拉長時還會再陡一點。位移別超過 4：
  /// 再大，膠囊中線兩側對不上，圖示的橫線會變成兩條。3 也避開：導覽外框離
  /// 膠囊邊緣正好那麼遠，會被拉成一道毛邊。
  static const TabPillLens lens = clearLens;

  /// 字最完整；導覽外框在膠囊裡看得到一圈細線。
  static const TabPillLens clearLens = (bend: 2, width: 110);

  /// 彎得明顯一點，外框那圈看不到；小字壓在邊上時有一點毛刺。
  static const TabPillLens strongLens = (bend: 4, width: 110);

  /// 最多沿著方向拉長幾成（同時壓扁同樣的比例），與多容易拉長。
  static const maxStretch = .14;
  static const stretchGain = .00009;

  /// 膠囊追手指的彈簧：越短越黏手，bounce 是衝過頭多少。
  static final follow = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 180),
    bounce: .05,
  );

  /// 放開後滑到最近一項的彈簧。
  static final land = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 380),
    bounce: .18,
  );

  /// 離落點不到幾項寬時放下（縮回平的膠囊）。
  static const dropWithin = .08;

  /// 玻璃浮現與褪掉的時間。
  static const appear = Duration(milliseconds: 140);
  static const fade = Duration(milliseconds: 260);
}

/// 手機的導覽膠囊：[Destination.tabs] 平分，選取的那項有一顆內嵌膠囊
/// （`.tab-ind`）。點一下換項目時膠囊用 spring 滑過去；按住或往旁邊拖時膠囊浮
/// 起來變成會折射的玻璃（[GlassPill]），跟著手指走，放開落在最近的一項、
/// 那時才換頁。手勢被系統收走時回到原本那一項。
///
/// 膠囊不在手指底下時，先滑到手指那一項再跟著走。鍵盤與螢幕閱讀器走每一項
/// 自己的按鈕，拖動不出現在語意裡。
class PhoneTabBar extends ConsumerStatefulWidget {
  const PhoneTabBar({
    super.key,
    required this.width,
    required this.current,
    required this.onTab,
  });

  /// 展開後的寬度；和搜尋互相變形的途中盒子比它窄，多的由玻璃裁掉。
  final double width;
  final Destination current;
  final ValueChanged<Destination> onTab;

  @override
  ConsumerState<PhoneTabBar> createState() => _PhoneTabBarState();
}

class _PhoneTabBarState extends ConsumerState<PhoneTabBar>
    with TickerProviderStateMixin {
  static const _pad = 4.0;
  static const _barHeight = 62.0;
  static const _pillHeight = 54.0;

  /// 膠囊的中心在第幾項（0 起，途中是小數）。
  late final _position = AnimationController.unbounded(
    vsync: this,
    value: _selected.toDouble(),
  );

  /// 拿起多少：玻璃的濃淡，與平的膠囊反過來。
  late final _lift = AnimationController(
    vsync: this,
    duration: TabPillFeel.appear,
    reverseDuration: TabPillFeel.fade,
    animationBehavior: AnimationBehavior.preserve,
  );

  /// 點下去時放大一點，240ms 後縮回。
  bool _pressing = false;

  /// 手指正拿著膠囊；放開後到落定前是 false、[_lift] 還沒回到 0。
  bool _held = false;

  /// 膠囊正被拿起或還在路上（放大的）。
  bool _lifted = false;

  /// 膠囊要去的位置，單位同 [_position]。
  double _target = 0;

  /// 拿起時膠囊的落點離手指多遠（項）：之後保持這個距離，不會跳到手指正中。
  double _grab = 0;

  int get _selected => Destination.tabs.indexOf(widget.current);
  double get _tabWidth => (widget.width - _pad * 2) / Destination.tabs.length;

  /// 亮起來的那一項：拿起到落定之間是會落在的那一項（換頁要過一兩格才傳回
  /// [PhoneTabBar.current]）。
  int get _highlighted => _lifted ? _target.round() : _selected;

  /// 拿起時大多少；減少動態效果時不放大。
  Size get _grow => _reduced ? Size.zero : TabPillFeel.grow;

  bool get _reduced => FmpMotion.reduced(context);

  @override
  void initState() {
    super.initState();
    _target = _position.value;
    _position.addListener(_dropWhenNear);
  }

  @override
  void didUpdateWidget(PhoneTabBar old) {
    super.didUpdateWidget(old);
    if (widget.current == old.current || _held) return;
    if (_selected < 0 || _target == _selected) return;
    _target = _selected.toDouble();
    if (_reduced) {
      _position.value = _target;
    } else {
      _position.animateTo(
        _target,
        duration: FmpMotion.spring,
        curve: FmpMotion.springCurve,
      );
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _lift.dispose();
    super.dispose();
  }

  void _press(Destination tab) {
    if (_held) return;
    setState(() => _pressing = true);
    Future<void>.delayed(const Duration(milliseconds: 240), () {
      if (mounted) setState(() => _pressing = false);
    });
    widget.onTab(tab);
  }

  /// 手指的 x 在第幾項（整數是那一項的正中）。
  double _tabAt(double x) => (x - _pad) / _tabWidth - .5;

  static double _inBar(double tab) =>
      tab.clamp(0.0, Destination.tabs.length - 1.0);

  /// [x] 是手指按下的地方：拖動要移過門檻才開始，那時手指可能已經到別項。
  void _pickUp(double x) {
    if (_selected < 0) return;
    final finger = _tabAt(x);
    _grab = _inBar(finger.roundToDouble()) - finger;
    setState(() {
      _held = true;
      _lifted = true;
    });
    _lift.forward();
    _moveTo(x);
    if (!_reduced) {
      _position.animateWith(
        _FollowSimulation(
          TabPillFeel.follow,
          _position.value,
          _position.velocity,
          () => _target,
        ),
      );
    }
  }

  void _moveTo(double x) {
    if (!_held) return;
    final before = _highlighted;
    _target = _inBar(_tabAt(x) + _grab);
    if (_reduced) _position.value = _target;
    if (_highlighted != before) setState(() {});
  }

  /// 放開（[cancelled] 是被系統收走）。
  void _letGo({bool cancelled = false}) {
    if (!_held) return;
    final next = cancelled ? _selected : _highlighted;
    setState(() => _held = false);
    _target = next.toDouble();
    if (_reduced) {
      _position.value = _target;
      _lift.value = 0;
      setState(() => _lifted = false);
    } else {
      _position.animateWith(
        SpringSimulation(
          TabPillFeel.land,
          _position.value,
          _target,
          _position.velocity,
          snapToEnd: true,
        ),
      );
      _dropWhenNear();
    }
    if (next != _selected) widget.onTab(Destination.tabs[next]);
  }

  void _dropWhenNear() {
    if (_held || !_lifted) return;
    if ((_position.value - _target).abs() > TabPillFeel.dropWithin) return;
    setState(() => _lifted = false);
    _lift.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final refracts = ref.watch(drawnGlassTierProvider) == GlassTier.refract;
    return RawGestureDetector(
      gestures: {
        _GrabRecognizer: GestureRecognizerFactoryWithHandlers<_GrabRecognizer>(
          _GrabRecognizer.new,
          (grab) => grab
            ..onStart = _pickUp
            ..onMove = _moveTo
            ..onEnd = _letGo
            ..onCancel = (() => _letGo(cancelled: true)),
        ),
      },
      excludeFromSemantics: true,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          Glass(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: widget.width,
              maxWidth: widget.width,
              child: _tabs(context, refracts: refracts),
            ),
          ),
          if (refracts)
            Positioned.fill(child: IgnorePointer(child: _glassPill())),
        ],
      ),
    );
  }

  /// 浮起來的玻璃膠囊；沒有拿起時不在。
  Widget _glassPill() => AnimatedBuilder(
    animation: Listenable.merge([_position, _lift]),
    builder: (context, _) {
      if (_lift.isDismissed) return const SizedBox.shrink();
      final rest = Size(_tabWidth, _pillHeight);
      return GlassPill(
        key: const Key('tab-glass-pill'),
        center: Offset(
          _pad + _tabWidth * (_position.value + .5),
          _barHeight / 2,
        ),
        lifted: _lifted,
        presence: _lift.value,
        restSize: rest,
        liftedSize: Size(rest.width + _grow.width, rest.height + _grow.height),
        bend: TabPillFeel.lens.bend,
        bendWidth: TabPillFeel.lens.width,
        maxStretch: _reduced ? 0 : TabPillFeel.maxStretch,
        stretchGain: TabPillFeel.stretchGain,
      );
    },
  );

  Widget _tabs(BuildContext context, {required bool refracts}) {
    final t = context.t;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: t.shell.nav.label,
      child: Stack(
        // 撐滿玻璃的高度：只有字與圖示那麼高時，選取膠囊會往下偏、被裁掉。
        fit: StackFit.expand,
        children: [
          // 減少動態效果：點一下時膠囊不滑、不放大，舊的在原地淡出、新的淡入。
          // 拖動時換成跟著手指的那一顆，放開時直接到位。
          if (_reduced && !_lifted)
            for (final (i, tab) in Destination.tabs.indexed)
              Positioned(
                left: _pad + _tabWidth * i,
                top: _pad,
                width: _tabWidth,
                height: _pillHeight,
                child: PreservedFade(
                  opacity: i == _selected ? 1 : 0,
                  child: _Indicator(key: Key('tab-indicator-${tab.name}')),
                ),
              )
          else if (_selected >= 0)
            _flatPill(refracts: refracts),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: _pad),
            child: Row(
              children: [
                for (final (i, tab) in Destination.tabs.indexed)
                  Expanded(child: _tab(context, i, tab)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 平的選取膠囊，在字與圖示底下。折射級拿起時淡掉，讓位給 [_glassPill]；
  /// 其他級一直是它，拿起時放大一點。
  Widget _flatPill({required bool refracts}) => AnimatedBuilder(
    animation: Listenable.merge([_position, _lift]),
    builder: (context, child) => Positioned(
      left: _pad + _tabWidth * _position.value,
      top: _pad,
      width: _tabWidth,
      height: _pillHeight,
      child: refracts
          ? Opacity(
              opacity: 1 - _lift.value,
              // 和玻璃膠囊一起放大縮小，交接時才不會看到兩圈框。
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(
                  1 + _grow.width / _tabWidth * _lift.value,
                  1 + _grow.height / _pillHeight * _lift.value,
                  1,
                ),
                child: child,
              ),
            )
          : child!,
    ),
    child: TweenAnimationBuilder<double>(
      tween: Tween(
        end: !_reduced && (_pressing || (_lifted && !refracts)) ? 1 : 0,
      ),
      duration: const Duration(milliseconds: 220),
      curve: FmpMotion.outCurve,
      // 高度到 1.14 剛好不超出導覽，再大上下緣會被裁平。
      builder: (context, p, child) => Transform(
        alignment: Alignment.center,
        transform: Matrix4.diagonal3Values(1 + .12 * p, 1 + .14 * p, 1),
        child: child,
      ),
      child: const _Indicator(key: Key('tab-indicator')),
    ),
  );

  Widget _tab(BuildContext context, int index, Destination tab) => ShellButton(
    onTap: () => _press(tab),
    selected: tab == widget.current,
    // 同選取膠囊（`.tab-ind`）的圓角。
    focusRadius: 27,
    // 選取的字色 out 280（`.tab` 的 color 過渡）。
    builder: (context, _) => PreservedTweenBuilder<Color>(
      value: index == _highlighted
          ? context.fmpColors.accent
          : context.fmpColors.glassInk,
      lerp: (a, b, t) => Color.lerp(a, b, t)!,
      builder: (context, color, _) =>
          _Tab(icon: tab.icon, label: tab.label(context.t), color: color),
    ),
  );
}

/// 追著會動的目標 [target] 走的彈簧，拿著時一直跑。手指每一格都在動，每動一次
/// 就換一個新的 [SpringSimulation] 的話，它永遠停在第 0 秒，膠囊不走。
class _FollowSimulation extends Simulation {
  _FollowSimulation(this.spring, this._x, this._v, this.target);

  final SpringDescription spring;
  final ValueGetter<double> target;
  double _x;
  double _v;
  double _time = 0;

  /// 時間只往前走：從上一格的位置與速度算到 [time]。
  @override
  double x(double time) {
    final dt = time - _time;
    if (dt > 0) {
      final step = SpringSimulation(spring, _x, target(), _v);
      _x = step.x(dt);
      _v = step.dx(dt);
      _time = time;
    }
    return _x;
  }

  @override
  double dx(double time) => _v;

  /// 放開時由落定的彈簧接手。
  @override
  bool isDone(double time) => false;
}

/// 「拿起」的手勢：按住 [TabPillFeel.hold]，或先往左右移過門檻，才算；先往
/// 上下移的放棄（系統的回主畫面手勢從這裡往上滑），短按留給按鈕。
///
/// 不用現成的水平拖動加長按：別的辨識器都放棄時，水平拖動會自動獲勝，往上滑
/// 也被它拿走；手勢被系統收走時它又回報成「放開」，分不出來。
class _GrabRecognizer extends OneSequenceGestureRecognizer {
  // 觸控板的雙指捲動不算拖。
  _GrabRecognizer()
    : super(
        supportedDevices: {...PointerDeviceKind.values}
          ..remove(PointerDeviceKind.trackpad),
      );

  /// 按下的地方與之後手指的位置，導覽自己的 x。
  ValueChanged<double>? onStart;
  ValueChanged<double>? onMove;
  VoidCallback? onEnd;
  VoidCallback? onCancel;

  int? _pointer;
  Offset _down = Offset.zero;
  double _x = 0;
  Timer? _timer;

  /// 動作夠明確了；手勢競技場判給它了。兩個都有才開始。
  bool _clear = false;
  bool _won = false;
  bool get _grabbed => _clear && _won;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    // 只跟第一根手指。
    if (_pointer != null) return;
    super.addAllowedPointer(event);
    _pointer = event.pointer;
    _down = event.localPosition;
    _x = _down.dx;
    _timer = Timer(TabPillFeel.hold, _claim);
  }

  void _claim() {
    if (_clear) return;
    _timer?.cancel();
    _clear = true;
    _won ? _start() : resolve(GestureDisposition.accepted);
  }

  void _start() {
    onStart?.call(_down.dx);
    if (_x != _down.dx) onMove?.call(_x);
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer != _pointer || _won) return;
    _won = true;
    if (_clear) _start();
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer) stopTrackingPointer(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      _x = event.localPosition.dx;
      if (_grabbed) return onMove?.call(_x);
      final moved = event.localPosition - _down;
      final slop = gestureSettings?.touchSlop ?? kTouchSlop;
      if (moved.dx.abs() > slop && moved.dx.abs() > moved.dy.abs()) {
        _claim();
      } else if (moved.dy.abs() > slop) {
        _giveUp(event.pointer);
      }
    } else if (event is PointerUpEvent) {
      if (_grabbed) onEnd?.call();
      _giveUp(event.pointer);
    } else if (event is PointerCancelEvent) {
      if (_grabbed) onCancel?.call();
      _giveUp(event.pointer);
    }
  }

  void _giveUp(int pointer) {
    if (!_won) resolve(GestureDisposition.rejected);
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _timer?.cancel();
    _pointer = null;
    _clear = _won = false;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  String get debugDescription => 'grab tab pill';
}

class _Indicator extends StatelessWidget {
  const _Indicator({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.fmpColors.glassPress,
      borderRadius: BorderRadius.circular(27),
      border: Border.all(
        color: const Color.fromRGBO(255, 255, 255, .25),
        width: .5,
      ),
    ),
  );
}

class _Tab extends StatelessWidget {
  const _Tab({required this.icon, required this.label, required this.color});

  final FmpIcons icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 54,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FmpIcon(icon, size: 25, strokeWidth: 1.7, color: color),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.2,
              fontWeight: FontWeight.w600,
              letterSpacing: .105,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
