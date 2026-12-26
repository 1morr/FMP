import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// 裝飾性動畫的時鐘：每秒只走 [hz] 次，畫面就只重畫那麼多次。
///
/// 為什麼不用 `Ticker`：它每個 vsync 都排一格。視窗裡有玻璃（backdrop
/// 濾鏡）時，一格就是整個視窗重新合成一次，再小的動畫也一樣貴。
///
/// App 不在前面時停下，回來從停下的地方接著走。[value] 是走過的秒數。
class PacedClock extends ChangeNotifier
    with WidgetsBindingObserver
    implements ValueListenable<double> {
  PacedClock({required this.hz});

  final int hz;
  Timer? _timer;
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

  void _sync() {
    if (!_wanted || !_front) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(Duration(microseconds: 1000000 ~/ hz), (_) {
      _seconds += 1 / hz;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    running = false;
    super.dispose();
  }
}
