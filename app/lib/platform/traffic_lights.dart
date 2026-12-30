import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/platform/window_chrome.dart';

/// 第一顆紅綠燈的左上角，從視窗左上量。手機寬、細欄、側欄與播放頁都是這個位置，視窗
/// 拉寬拉窄時燈才不會動：三顆共 60 寬，在細欄（視窗 8 到 88）裡置中（`DESIGN.md`
/// 第 9 節）。
const trafficLightsOrigin = Offset(18, 22);

/// 三顆燈的大小；系統畫的，不跟著介面放大。
const _lightsSize = Size(60, 14);

/// 介面放大 [scale] 倍時的燈位。跟著視窗放大時一格都不動；固定的大小讓燈留在放大後的
/// 細欄中間，拖動視窗時大小不變，燈也不動。只有固定的大小放不下、正在退小的那段寬度，
/// 燈會跟著細欄移動。
Offset trafficLightsOriginAt(double scale, {required bool followsWindow}) =>
    followsWindow || scale == 1
    ? trafficLightsOrigin
    : (trafficLightsOrigin & _lightsSize).center * scale -
          _lightsSize.center(Offset.zero);

/// macOS 的紅綠燈，掛在 App 的根（`buildRoot`）：畫完第一幀就經 `fmp/window` 的
/// `setTrafficLights` 告訴原生端（`macos/Runner/MainFlutterWindow.swift`）放在
/// [trafficLightsOriginAt]，紅綠燈這時才露出來；介面大小變了再送一次。其他平台只放 [child]。
///
/// 反方向也走同一個頻道：進出全螢幕時原生端送 `setFullScreen`，回燈位時也說現在是
/// 不是全螢幕（只用這一次）；留位的地方都讀 [insetOf]。
class TrafficLights extends StatefulWidget {
  const TrafficLights({super.key, required this.child});

  final Widget child;

  /// 內容頂端現在要不要讓出紅綠燈的位置：macOS 的視窗要，全螢幕時不用（紅綠燈
  /// 收在螢幕頂端，滑鼠移上去才出現）。
  static bool insetOf(BuildContext context) =>
      WindowChrome.insetTrafficLights &&
      !(context
              .dependOnInheritedWidgetOfExactType<_TrafficLightsScope>()
              ?.fullScreen ??
          false);

  @override
  State<TrafficLights> createState() => _TrafficLightsState();
}

class _TrafficLightsState extends State<TrafficLights> {
  static const _channel = MethodChannel('fmp/window');

  /// 現在是不是全螢幕；null 是原生端還沒說過。
  bool? _fullScreen;

  /// 要放的燈位；null 是還沒算過。
  Offset? _origin;

  @override
  void initState() {
    super.initState();
    if (!WindowChrome.insetTrafficLights) return;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'setFullScreen':
          _setFullScreen(call.arguments as bool);
        case 'resizingTo':
          // 視窗要用動畫走到這麼大；走完是 null。
          final size = call.arguments as Map<Object?, Object?>?;
          InterfaceScaleBinding.maybeInstance?.windowGoingTo(
            size == null
                ? null
                : Size(size['width']! as double, size['height']! as double),
          );
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!WindowChrome.insetTrafficLights) return;
    final origin = trafficLightsOriginAt(
      InterfaceScale.of(context),
      followsWindow: InterfaceScale.followsWindow(context),
    );
    if (origin == _origin) return;
    _origin = origin;
    SchedulerBinding.instance.addPostFrameCallback((_) => _place(origin));
  }

  Future<void> _place(Offset origin) async {
    // 回的是現在是不是全螢幕：開 App 時就在全螢幕、熱重啟，都靠它知道。先收到
    // `setFullScreen` 的話就聽它的，晚到的回覆不蓋掉它。
    final value = await _channel.invokeMethod<bool>('setTrafficLights', {
      'x': origin.dx,
      'y': origin.dy,
    });
    if (value != null && _fullScreen == null) _setFullScreen(value);
  }

  void _setFullScreen(bool value) {
    if (mounted && value != _fullScreen) setState(() => _fullScreen = value);
  }

  @override
  Widget build(BuildContext context) => _TrafficLightsScope(
    fullScreen: _fullScreen ?? false,
    child: widget.child,
  );
}

class _TrafficLightsScope extends InheritedWidget {
  const _TrafficLightsScope({required this.fullScreen, required super.child});

  final bool fullScreen;

  @override
  bool updateShouldNotify(_TrafficLightsScope old) =>
      old.fullScreen != fullScreen;
}

/// 會隨進出全螢幕換高度的留白：和視窗一起過去，不在頭尾跳一下。
class TrafficLightsGap extends StatelessWidget {
  const TrafficLightsGap({
    super.key,
    required this.shown,
    required this.hidden,
  });

  /// 讓出紅綠燈時、不用讓時的高度。
  final double shown;
  final double hidden;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: fullScreenMotion(context),
    curve: Curves.easeInOut,
    height: TrafficLights.insetOf(context) ? shown : hidden,
  );
}

/// 版面跟著進出全螢幕移動的時間；減少動態效果時直接到位。
Duration fullScreenMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 280);
