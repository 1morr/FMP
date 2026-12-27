import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// 裝飾性動畫共用的拍子：一秒 [hz] 次，所有聽眾在同一輪事件裡一起動，畫面只
/// 重畫一次。各用各的計時器時拍子錯開，一秒要畫的格數會加起來。
///
/// 為什麼不用 `Ticker`：它每個 vsync 都排一格。視窗裡有玻璃（backdrop
/// 濾鏡）時，一格就是整個視窗重新合成一次，再小的動畫也一樣貴（決定 0134、
/// 0144；`test/architecture/repeating_animation_guard_test.dart` 擋）。
abstract final class SharedBeat {
  static const hz = 12;
  static const period = Duration(microseconds: 1000000 ~/ hz);

  static final _listeners = <VoidCallback>{};
  static Timer? _timer;

  static void add(VoidCallback listener) {
    _listeners.add(listener);
    _timer ??= Timer.periodic(period, (_) {
      for (final listener in [..._listeners]) {
        if (_listeners.contains(listener)) listener();
      }
    });
  }

  static void remove(VoidCallback listener) {
    _listeners.remove(listener);
    if (_listeners.isNotEmpty) return;
    _timer?.cancel();
    _timer = null;
  }
}

/// 裝飾性動畫的時鐘，跟著 [SharedBeat] 走。[value] 是走過的秒數。
///
/// App 不在前面時停下，回來從停下的地方接著走。
class PacedClock extends ChangeNotifier
    with WidgetsBindingObserver
    implements ValueListenable<double> {
  bool _wanted = false;
  bool _front = true;
  double _seconds = 0;

  @override
  double get value => _seconds;

  bool get running => _wanted;

  set running(bool wanted) {
    if (wanted == _wanted) return;
    _wanted = wanted;
    if (wanted) {
      WidgetsBinding.instance.addObserver(this);
      _front = _isFront(WidgetsBinding.instance.lifecycleState);
    } else {
      WidgetsBinding.instance.removeObserver(this);
    }
    _sync();
  }

  static bool _isFront(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _front = _isFront(state);
    _sync();
  }

  void _sync() => _wanted && _front
      ? SharedBeat.add(_advance)
      : SharedBeat.remove(_advance);

  void _advance() {
    _seconds += 1 / SharedBeat.hz;
    notifyListeners();
  }

  @override
  void dispose() {
    running = false;
    super.dispose();
  }
}
