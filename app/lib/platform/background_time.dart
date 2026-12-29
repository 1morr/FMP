import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:fmp/playback/playback.dart';

/// 這個平台要不要另外要背景時間（[BackgroundTime]）：只有 iOS。背景中的播放一停，
/// 系統就會凍結 App（Apple〈Background Execution〉），等網路時沒有聲音，所以用
/// `beginBackgroundTask` 要一段時間；用完就停在暫停，不放無聲音檔繞過（決定
/// 0155）。Android 有前景服務，桌面不凍結。
BackgroundTime? createBackgroundTime() =>
    Platform.isIOS ? IosBackgroundTime() : null;

/// 接 `ios/Runner/AppDelegate.swift` 的 `fmp/background_time`。
class IosBackgroundTime implements BackgroundTime {
  IosBackgroundTime() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'expired') _onExpired?.call();
    });
  }

  static const _channel = MethodChannel('fmp/background_time');
  void Function()? _onExpired;

  @override
  void begin(void Function() onExpired) {
    _onExpired = onExpired;
    _call('begin');
  }

  @override
  void end() {
    _onExpired = null;
    _call('end');
  }

  /// 要不到就照沒有的樣子等，不影響播放。
  void _call(String method) =>
      unawaited(_channel.invokeMethod<void>(method).catchError((Object _) {}));
}
