import 'package:fmp/platform/interface_scale.dart';
import 'package:integration_test/integration_test.dart';

/// 實跑的 binding 加上介面縮放（產品的 `FmpBinding` 用同一個 mixin）。要驗縮放的情境用
/// 它；其他情境用原本的，介面大小一律是 100%。
class ScaledIntegrationBinding extends IntegrationTestWidgetsFlutterBinding
    with InterfaceScaleBinding {
  static ScaledIntegrationBinding? _instance;

  static ScaledIntegrationBinding ensureInitialized() =>
      _instance ??= ScaledIntegrationBinding();
}
