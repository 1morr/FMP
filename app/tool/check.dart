import 'dart:io';

import 'src/gate.dart';
import 'src/steps.dart' show runSteps;

/// 新版的閘門（docs/development.md〈開發環境與閘門〉）。在 `app/` 裡跑：
///
///     dart run tool/check.dart --quick
///     dart run tool/check.dart
///     dart run tool/check.dart --skip-windows
///
/// `--quick`：產生 i18n、codegen、format、analyze、單元測試、schema 快照檢查、
/// 文件閘門。
/// 完整版：quick 之後先掃整個工作樹的密鑰、本機路徑與使用者名稱（gitleaks）與新版依賴漏洞
/// （osv-scanner），再在 macOS、iOS 模擬器、Android 模擬器、Windows（`winpc`）
/// 建置並跑 integration_test（一種裝置一段，只在那一段拿跨
/// worktree 的鎖 `SharedDevices`），最後檢查插件打包產物是否最新。步驟見 [gateSteps]，前置條件與鎖見 docs/development.md〈開發環境與閘門〉。
/// `--skip-windows`：完整版不碰 `winpc`，Windows 的同步、建置與
/// integration_test 列成 SKIP、不算失敗。
Future<void> main(List<String> args) async {
  final app = File.fromUri(Platform.script).parent.parent;
  final steps = gateSteps(
    quick: args.contains('--quick'),
    skipWindows: args.contains('--skip-windows'),
    app: app,
    shell: gateShell(),
    out: stdout,
  );
  exit(await runSteps(steps, stdout));
}
