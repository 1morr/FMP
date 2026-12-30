import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/interface_scale.dart';

/// 單元測試的 binding 加上介面縮放。
class ScaledTestBinding extends AutomatedTestWidgetsFlutterBinding
    with InterfaceScaleBinding {
  static ScaledTestBinding? _instance;

  static ScaledTestBinding ensureInitialized() =>
      _instance ??= ScaledTestBinding();

  @override
  TestDefaultBinaryMessenger createBinaryMessenger() =>
      _ScaledTestMessenger(super.createBinaryMessenger(), scaleOutgoing);
}

/// 送出去的訊息和產品一樣先換算，再交給測試的攔截。
class _ScaledTestMessenger extends TestDefaultBinaryMessenger {
  _ScaledTestMessenger(super.delegate, this._outgoing);

  final ByteData? Function(String channel, ByteData? message) _outgoing;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) =>
      super.send(channel, _outgoing(channel, message));
}
