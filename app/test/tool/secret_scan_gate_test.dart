import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/secret_scan_gate.dart';
import '../../tool/src/steps.dart';
import 'support/fake_credentials.dart';
import 'support/fake_local.dart';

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

  late Directory fakeBin;
  final realPath = env['PATH']!;

  setUp(() {
    out.clear();
    final (bin, path) = fakeIdPath(realPath);
    fakeBin = bin;
    env['PATH'] = path;
    repo = Directory.systemTemp.createTempSync('fmp_secret_gate_');
    Process.runSync(
      'git',
      ['init', '-q'],
      workingDirectory: repo.path,
      environment: env,
      includeParentEnvironment: false,
    );
    for (final config in [
      '.gitleaks.toml',
      '.gitleaks-report.tmpl',
      'scripts/gitleaks_config.sh',
    ]) {
      write(config, File('../$config').readAsStringSync());
    }
    write('.gitignore', 'build/\n');
    write('lib/a b/設定.dart', 'void main() {}\n');
  });
  tearDown(() {
    repo.deleteSync(recursive: true);
    fakeBin.deleteSync(recursive: true);
  });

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

  // 三個音源的登入憑證（`.gitleaks.toml` 的自訂規則）。
  for (final c in fakeCredentials) {
    final forms = {
      'a Cookie header': 'Cookie: buvid3=x; ${c.header}=${c.value}; a=b\n',
      'JSON': '{"${c.header}": "${c.value}"}\n',
      'JSON inside a JSON string':
          '{"body": "{\\"${c.header}\\":\\"${c.value}\\"}"}\n',
      'a cookie export': '{"name": "${c.header}", "value": "${c.value}"}\n',
      'a cookies.txt line':
          '.example.invalid\tTRUE\t/\tTRUE\t1790000000\t${c.header}\t${c.value}\n',
      'a DevTools table row': '${c.header}\t${c.value}\t.example.invalid\t/\n',
      'a Dart constant': "const ${c.constant} = '${c.value}';\n",
      'a wrapped constant': "const ${c.constant} =\n    '${c.value}';\n",
      'a TypeScript constant': "const ${c.constant}: string = '${c.value}';\n",
      'a TypeScript union type':
          "const ${c.constant}: string | undefined = '${c.value}';\n",
      'a suffixed name': "const ${c.constant}Cookie = '${c.value}';\n",
      'a triple-quoted string': "const ${c.constant} = '''${c.value}''';\n",
      'a multi-line string': 'const ${c.constant} = """\n${c.value}\n""";\n',
    };
    for (final MapEntry(key: form, value: content) in forms.entries) {
      // Google token 靠自己的前綴認，沒有名稱與寫法之分。
      test('${c.rule} is found in $form, without printing any of it', () async {
        write('lib/leak.txt', content);

        final shell = _CleanGitShell(env);
        expect(await runStep(shell), isFalse);
        expect(shell.printed, contains('${c.rule} lib/leak.txt:'));
        expect(leakedFragments(shell.printed, [c.value]), isEmpty);
      });
    }
  }

  for (final name in ['__csrf_token', 'csrf_token', 'csrfToken']) {
    for (final content in [
      'Cookie: $name=${fakeCredentials[4].value}\n',
      'https://example.invalid/weapi?$name=${fakeCredentials[4].value}\n',
    ]) {
      test('netease-csrf is found as ${content.split('=').first}', () async {
        write('lib/leak.txt', content);

        final shell = _CleanGitShell(env);
        expect(await runStep(shell), isFalse);
        expect(shell.printed, contains('netease-csrf'));
      });
    }
  }

  test('several credentials on one line print no fragment of any', () async {
    final line = [
      for (final c in fakeCredentials) '"${c.constant}":"${c.value}"',
    ].join(',');
    write('lib/leak.json', '{$line}\n');

    final shell = _CleanGitShell(env);
    expect(await runStep(shell), isFalse);
    expect(
      leakedFragments(shell.printed, fakeCredentials.map((c) => c.value)),
      isEmpty,
    );
  });

  // 只吃到前半段的話，剩下的尾段會留在別的工具的遮蔽輸出裡。
  final wholeValues = {
    'a dotted Google token': dottedGoogleTokens[0],
    'a ya29.c. token': dottedGoogleTokens[1],
    'an unencoded SESSDATA': fakeCredentials[1].value,
  };
  for (final MapEntry(key: name, value: secret) in wholeValues.entries) {
    test('$name is matched as a whole', () {
      write('lib/leak.txt', "const sessdata = '$secret';\n");

      final result = Process.runSync(
        'gitleaks',
        ['dir', '--no-banner', '--report-format=json', '--report-path=-', '.'],
        workingDirectory: repo.path,
        environment: env,
        includeParentEnvironment: false,
      );
      final secrets = [
        for (final finding in jsonDecode('${result.stdout}') as List)
          (finding as Map)['Secret'],
      ];
      expect(secrets, contains(secret));
    });
  }

  // 假的公開簽名：值的樣式和真的一樣，但名稱不在規則裡。
  final hex32 = 'a1b2c3d4' * 4;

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
          '{"SESSDATA": "***", "access_token": "ya29.***"}\n'
          'const sessdataCookie: string = "test";\n'
          "const csrfToken = 'fake-csrf-token';\n"
          'SESSDATA\ttoken\t.example.invalid\n'
          'ya29.c.***\n',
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
      ...'\nSESSDATA=${fakeCredentials.first.value}\n'.codeUnits,
      0,
    ]);

    expect(await runStep(), isFalse);
  });

  for (final MapEntry(key: name, value: line) in localLines.entries) {
    test('$name is found, without printing the line', () async {
      write('lib/leak.txt', 'first\n$line\n');

      final shell = _CleanGitShell(env);
      expect(await runStep(shell), isFalse);
      expect(shell.printed, contains('lib/leak.txt:2'));
      expect(shell.printed, isNot(contains(line)));
    });
  }

  test('placeholders and words that only contain the name pass', () async {
    write('lib/a.md', '${placeholderLines.join('\n')}\n');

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
