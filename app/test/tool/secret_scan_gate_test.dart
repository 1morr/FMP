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

  // 三個音源的登入憑證（`.gitleaks.toml` 的自訂規則）。值照真值的長度與
  // 字元樣式在執行時接出來。
  final hex32 = 'a1b2c3d4' * 4;
  final credentials = [
    (
      rule: 'bilibili-sessdata',
      header: 'SESSDATA',
      constant: 'sessdata',
      value: ['1a2b3c4d', '1790000000', 'e5f6a*b1CjAabc'].join('%2C'),
    ),
    (
      rule: 'bilibili-sessdata',
      header: 'SESSDATA',
      constant: 'sessData',
      value: ['1a2b3c4d', '1790000000', 'e5f6a*b1'].join(','),
    ),
    (
      rule: 'bilibili-bili-jct',
      header: 'bili_jct',
      constant: 'biliJct',
      value: hex32,
    ),
    (
      rule: 'netease-music-u',
      header: 'MUSIC_U',
      constant: 'musicU',
      value: '00$hex32$hex32',
    ),
    (rule: 'netease-csrf', header: '__csrf', constant: 'csrf', value: hex32),
    (
      rule: 'google-access-token',
      header: 'token',
      constant: 'accessToken',
      value: ['ya29', 'a0Ab_${hex32 * 2}-x'].join('.'),
    ),
    (rule: 'bilibili-upsig', header: 'upsig', constant: 'upsig', value: hex32),
  ];

  for (final c in credentials) {
    final forms = {
      'a Cookie header': 'Cookie: buvid3=x; ${c.header}=${c.value}; a=b\n',
      'JSON': '{"${c.header}": "${c.value}"}\n',
      'JSON inside a JSON string':
          '{"body": "{\\"${c.header}\\":\\"${c.value}\\"}"}\n',
      'a cookie export': '{"name": "${c.header}", "value": "${c.value}"}\n',
      'a Dart constant': "const ${c.constant} = '${c.value}';\n",
      'a wrapped constant': "const ${c.constant} =\n    '${c.value}';\n",
    };
    for (final MapEntry(key: form, value: content) in forms.entries) {
      test('${c.rule} is found in $form, without printing it', () async {
        write('lib/leak.txt', content);

        final shell = _CleanGitShell(env);
        expect(await runStep(shell), isFalse);
        expect(shell.printed, contains(c.rule));
        expect(shell.printed, isNot(contains(c.value)));
      });
    }
  }

  test('a header with several credentials prints none of them', () async {
    write(
      'lib/leak.txt',
      'Cookie: ${credentials.map((c) => '${c.header}=${c.value}').join('; ')}\n',
    );

    final shell = _CleanGitShell(env);
    expect(await runStep(shell), isFalse);
    for (final c in credentials) {
      expect(shell.printed, isNot(contains(c.value)), reason: c.rule);
    }
  });

  test('short fake values, masks and public signatures pass', () async {
    write(
      'lib/fake.txt',
      'Cookie: SESSDATA=token; bili_jct=bili-jct; MUSIC_U=music-u; '
          '__csrf=csrf\n'
          'SESSDATA=bilibili-session; MUSIC_U=existing-music-u\n'
          "const sessdata = 'new-sessdata';\n"
          "const musicU = 'existing-music-u';\n"
          'https://example.invalid/a.m4s?deadline=1790000000&upsig=0123abcdef'
          '&w_rid=$hex32\n'
          'https://example.invalid/a.m4s?deadline=1790000000&upsig=***\n'
          '{"SESSDATA": "***", "access_token": "ya29.***"}\n',
    );

    expect(await runStep(), isTrue, reason: '$out');
  });

  // docs/development.md：git 的差異不含二進位檔的內容，只有完整閘門掃得到（認得出
  // 類型的二進位檔，例如圖片、SQLite、zip，兩邊都不掃）。
  test('a credential inside a file git treats as binary is found', () async {
    File('${repo.path}/lib/blob.dat').writeAsBytesSync([
      0,
      1,
      2,
      0,
      ...'\nSESSDATA=${credentials.first.value}\n'.codeUnits,
      0,
    ]);

    expect(await runStep(), isFalse);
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
  String printed = '';

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory workingDirectory,
  }) async {
    final result = await Process.run(
      executable,
      arguments,
      workingDirectory: workingDirectory.path,
      environment: env,
      includeParentEnvironment: false,
    );
    printed = '${result.stdout}${result.stderr}';
    return result.exitCode;
  }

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
