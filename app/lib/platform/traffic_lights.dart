import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fmp/platform/window_chrome.dart';

/// macOS 紅綠燈燈位的提供方，掛在 App 的根（`buildRoot`）。底下的
/// [TrafficLightsArea] 向它登記；每一幀結束時，有看得到的燈位就經 `fmp/window`
/// 的 `setTrafficLights` 送它的位置，一個都沒有（沒有側欄或細欄的畫面、被不透明
/// 的頁蓋住）就送 null，原生端（`macos/Runner/MainFlutterWindow.swift`）把紅綠燈
/// 放回系統原位，畫面不必各自記得送。同一幀裡側欄換成細欄不會先送 null。
/// 版面是哪一級由 Dart 決定，原生端不重抄斷點。其他平台只放 [child]。
///
/// 反方向也走同一個頻道：進出全螢幕時原生端送 `setFullScreen`，送燈位時也回現在是不是
/// 全螢幕（只用第一次）；留位的地方都讀 [insetOf]。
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
  static const _unsent = Object();

  final _areas = <_TrafficLightsAreaState>{};
  bool _scheduled = false;

  /// 現在是不是全螢幕；null 是原生端還沒說過。
  bool? _fullScreen;

  /// 上一次送出的燈位（null 是沒有燈位）；沒變就不再送。
  Object? _sent = _unsent;

  @override
  void initState() {
    super.initState();
    if (WindowChrome.insetTrafficLights) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'setFullScreen') {
          _setFullScreen(call.arguments as bool);
        }
      });
    }
    _changed();
  }

  /// 燈位可能變了：這一幀排版完再量。
  void _changed() {
    if (!WindowChrome.insetTrafficLights || _scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _report())
      ..ensureVisualUpdate();
  }

  void _report() {
    _scheduled = false;
    if (!mounted) return;
    final spot = _areas.map((area) => area._measure()).nonNulls.firstOrNull;
    if (_sent != _unsent && mapEquals(spot, _sent as Map<String, double>?)) {
      return;
    }
    _sent = spot;
    // 回的是現在是不是全螢幕：開 App 時就在全螢幕、熱重啟，都靠它知道。說過以後就只聽
    // `setFullScreen`，晚到的回覆不蓋掉它。
    _channel.invokeMethod<bool>('setTrafficLights', spot).then((value) {
      if (value != null && _fullScreen == null) _setFullScreen(value);
    });
  }

  void _setFullScreen(bool value) {
    if (mounted && value != _fullScreen) setState(() => _fullScreen = value);
  }

  @override
  Widget build(BuildContext context) => _TrafficLightsScope(
    state: this,
    fullScreen: _fullScreen ?? false,
    child: widget.child,
  );
}

class _TrafficLightsScope extends InheritedWidget {
  const _TrafficLightsScope({
    required this.state,
    required this.fullScreen,
    required super.child,
  });

  final _TrafficLightsState state;
  final bool fullScreen;

  @override
  bool updateShouldNotify(_TrafficLightsScope old) =>
      old.fullScreen != fullScreen;
}

/// 紅綠燈那一列在視窗裡的框與燈位。側欄、細欄與蓋住它們的播放頁都用這一組，
/// 換頁時燈才不會動。
typedef TrafficLightsPlace = ({
  double left,
  double top,
  double width,
  Offset spot,
});
const TrafficLightsPlace sideBarLights = (
  left: 16,
  top: 8,
  width: 232,
  spot: Offset(8, 14),
);
const TrafficLightsPlace navRailLights = (
  left: 14,
  top: 8,
  width: 60,
  spot: Offset(7, 14),
);

/// 側欄或細欄頂端讓給紅綠燈的那一列。量出它在視窗裡的框交給 [TrafficLights]：
/// 第一顆按鈕的左上角照稿放在離這一列左上 [spot] 的地方；原生按鈕比稿上的燈大，
/// 照稿會超出這一列時，原生端改成在 `minX`…`maxX` 裡置中（事實 M13）。
class TrafficLightsArea extends StatefulWidget {
  const TrafficLightsArea({super.key, required this.spot, required this.child});

  final Offset spot;
  final Widget child;

  @override
  State<TrafficLightsArea> createState() => _TrafficLightsAreaState();
}

class _TrafficLightsAreaState extends State<TrafficLightsArea> {
  _TrafficLightsState? _lights;

  @override
  Widget build(BuildContext context) {
    _lights = context
        .getInheritedWidgetOfExactType<_TrafficLightsScope>()
        ?.state;
    // 被不透明的頁蓋住時 Overlay 把它的 TickerMode 關掉，當作看不到。
    if (TickerMode.valuesOf(context).enabled) {
      _lights?._areas.add(this);
    } else {
      _lights?._areas.remove(this);
    }
    _lights?._changed();
    return widget.child;
  }

  @override
  void dispose() {
    _lights?._areas.remove(this);
    _lights?._changed();
    super.dispose();
  }

  Map<String, double>? _measure() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    return {
      'x': topLeft.dx + widget.spot.dx,
      'y': topLeft.dy + widget.spot.dy,
      'minX': topLeft.dx,
      'maxX': topLeft.dx + box.size.width,
    };
  }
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
