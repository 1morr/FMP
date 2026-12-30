import 'dart:async';

import '../support/no_network.dart';
import '../support/scaled_test_binding.dart';

/// 這個目錄的測試用會縮放的 binding（產品的 `FmpBinding` 用同一個 mixin）；
/// 其他目錄用 Flutter 預設的測試 binding，介面大小一律是 100%。
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ScaledTestBinding.ensureInitialized();
  installNoNetworkGuard();
  await testMain();
}
