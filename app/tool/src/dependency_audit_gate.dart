import 'dart:io';

import 'steps.dart';

/// 找不到 osv-scanner 時印出的安裝方式。
const osvScannerInstallHint =
    'osv-scanner not found. Install it with `brew install osv-scanner` '
    '(other platforms: https://google.github.io/osv-scanner/installation/).';

/// 新版要掃的 lockfile（相對 `app/`）。
const dependencyAuditLockfiles = ['pubspec.lock', 'plugins/package-lock.json'];

/// osv-scanner 的忽略設定檔（相對 `app/`）；以 `--config` 套用到全部 lockfile
/// （預設只套用與設定檔同目錄的 lockfile，不會繼承到 `plugins/`）。
const osvScannerConfig = 'osv-scanner.toml';

/// 閘門的依賴漏洞掃描（docs/development.md〈開發環境與閘門〉）：用 osv-scanner 一次掃
/// [dependencyAuditLockfiles]，有已知漏洞、缺 lockfile 或找不到工具時失敗。
CheckStep dependencyAuditStep({
  required Directory app,
  required Shell shell,
  required StringSink out,
}) {
  return CheckStep('dependency audit (osv-scanner)', () async {
    final missing = [
      for (final path in dependencyAuditLockfiles)
        if (!File('${app.path}/$path').existsSync()) path,
    ];
    if (missing.isNotEmpty) {
      out.writeln(
        'Missing lockfile(s) for dependency audit: ${missing.join(', ')}.',
      );
      return false;
    }

    final config = File('${app.path}/$osvScannerConfig');
    final args = [
      'scan',
      'source',
      if (config.existsSync()) ...['--config', osvScannerConfig],
      for (final lockfile in dependencyAuditLockfiles) ...[
        '--lockfile',
        lockfile,
      ],
    ];
    try {
      return await shell.run('osv-scanner', args, workingDirectory: app) == 0;
    } on ProcessException {
      out.writeln(osvScannerInstallHint);
      return false;
    }
  });
}
