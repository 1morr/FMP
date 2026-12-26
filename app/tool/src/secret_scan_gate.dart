import 'dart:io';

import 'steps.dart';

/// 找不到 gitleaks 時印出的安裝方式（`.githooks/pre-commit` 印同一句）。
const gitleaksInstallHint =
    'gitleaks not found. Install it with `brew install gitleaks` '
    '(other platforms: https://github.com/gitleaks/gitleaks/releases).';

/// 閘門的密鑰掃描（docs/development.md〈開發環境與閘門〉）：掃 [repo] 工作樹裡
/// 會進 repo 的檔，也就是追蹤中的檔加上沒被忽略的新檔，內容以磁碟上的為準。
///
/// `gitleaks dir` 只收一個目錄、也不看 `.gitignore`，直接掃 [repo] 會掃到
/// 建置產物與本機的密鑰檔，所以先把那些檔照原路徑複製到暫存目錄再掃；
/// `.gitleaks.toml` 跟著複製過去，裡面的路徑樣式照常比對。
CheckStep secretScanStep({
  required Directory repo,
  required Shell shell,
  required StringSink out,
}) {
  return CheckStep('secret scan (gitleaks)', () async {
    final listed = await shell.capture('git', [
      'ls-files',
      '-z',
      '--cached',
      '--others',
      '--exclude-standard',
    ], workingDirectory: repo);
    final temp = Directory.systemTemp.createTempSync('fmp_secrets_');
    try {
      for (final path in listed.split('\u0000')) {
        final source = File('${repo.path}/$path');
        // 追蹤中但已從工作樹刪掉的檔沒有內容可掃。
        if (path.isEmpty || !source.existsSync()) continue;
        final target = File('${temp.path}/$path');
        target.parent.createSync(recursive: true);
        source.copySync(target.path);
      }
      return await shell.run('gitleaks', [
            'dir',
            '--redact',
            '--no-banner',
            // 只印規則、檔案、行號。不用 --verbose：它印的前後文會帶出同一行
            // 的其他憑證。
            '--report-format=template',
            '--report-template=${repo.absolute.path}/.gitleaks-report.tmpl',
            '--report-path=-',
            '.',
          ], workingDirectory: temp) ==
          0;
    } on ProcessException {
      out.writeln(gitleaksInstallHint);
      return false;
    } finally {
      temp.deleteSync(recursive: true);
    }
  });
}
