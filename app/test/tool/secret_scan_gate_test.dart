import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/secret_scan_gate.dart';
import '../../tool/src/steps.dart';

/// 完整版閘門的密鑰掃描：掃工作樹裡會進 repo 的檔（追蹤中的，加沒被忽略的
/// 新檔）。跑真的 git、gitleaks 與 `.gitleaks.toml`。
void main() {
  late Directory repo;
  final out = StringBuffer();

  // 在執行時才接起來：寫成整段的話，這個檔自己就過不了掃描。
  final fakeToken = ['ghp', 'R7kq2mXv9TzL4bNc8WdY1sFh6JgP3aQe5uVo'].join('_');

  // 這支測試可能在 pre-commit 裡被跑到，不能讓暫存 repo 繼承 GIT_*。
  final env = {
    for (final MapEntry(:key, :value) in Platform.environment.entries)
      if (!key.startsWith('GIT_')) key: value,
  };

  void write(String path, String content) => File('${repo.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  Future<bool> runStep([Shell? shell]) => secretScanStep(
    repo: repo,
    shell: shell ?? _CleanGitShell(env),
    out: out,
  ).run();

  setUp(() {
    out.clear();
    repo = Directory.systemTemp.createTempSync('fmp_secret_gate_');
    Process.runSync(
      'git',
      ['init', '-q'],
      workingDirectory: repo.path,
      environment: env,
      includeParentEnvironment: false,
    );
    write('.gitleaks.toml', File('../.gitleaks.toml').readAsStringSync());
    write('.gitignore', 'build/\n');
    write('lib/a b/設定.dart', 'void main() {}\n');
  });
  tearDown(() => repo.deleteSync(recursive: true));

  test('passes on a clean tree; ignored files are not scanned', () async {
    write('build/out.txt', "token = '$fakeToken'\n");

    expect(await runStep(), isTrue, reason: '$out');
  });

  test('fails on a token in a file that is not committed yet', () async {
    write('lib/a b/設定.dart', "const token = '$fakeToken';\n");

    expect(await runStep(), isFalse);
  });

  // `.gitleaks.toml` 排除的是舊版裡的公開值；同一個值可能被不只一條規則
  // 命中，所以拿真的檔案掃。
  test('the excluded public values in the legacy app pass', () async {
    for (final path in [
      'lib/core/utils/innertube_utils.dart',
      'lib/core/utils/netease_crypto.dart',
      'test/core/logger/redaction_test.dart',
    ]) {
      write(path, File('../$path').readAsStringSync());
    }

    expect(await runStep(), isTrue, reason: '$out');
  });

  test('without gitleaks it fails and says how to install it', () async {
    expect(await runStep(_NoGitleaksShell(env)), isFalse);
    expect(out.toString(), contains('brew install gitleaks'));
  });
}

/// 真的跑指令，但不帶 GIT_*。
class _CleanGitShell implements Shell {
  _CleanGitShell(this.env);

  final Map<String, String> env;

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory workingDirectory,
  }) async => (await Process.run(
    executable,
    arguments,
    workingDirectory: workingDirectory.path,
    environment: env,
    includeParentEnvironment: false,
  )).exitCode;

  @override
  Future<String> capture(
    String executable,
    List<String> arguments, {
    required Directory workingDirectory,
  }) async =>
      (await Process.run(
            executable,
            arguments,
            workingDirectory: workingDirectory.path,
            environment: env,
            includeParentEnvironment: false,
          )).stdout
          as String;
}

class _NoGitleaksShell extends _CleanGitShell {
  _NoGitleaksShell(super.env);

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory workingDirectory,
  }) => throw ProcessException(executable, arguments, 'not found', 2);
}
