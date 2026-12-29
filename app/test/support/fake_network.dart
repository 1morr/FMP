import 'dart:async';

import 'package:fmp/playback/network_check.dart';

/// 測試用的 [NetworkCheck]：不連線，網路在不在由測試說。
class FakeNetwork implements NetworkCheck {
  bool up = true;

  /// 依序被問過的主機。
  final asked = <String>[];

  /// 設了就讓檢查等它完成才回答。
  Completer<void>? hold;

  @override
  Future<bool> reaches(String host) async {
    asked.add(host);
    await hold?.future;
    return up;
  }
}
