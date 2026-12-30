import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/fake_credentials.dart';
import 'support/fake_local.dart';

/// `.githooks/pre-commit`：每次 commit 先用 gitleaks 掃 staged 的改動（真的
/// gitleaks 加真的 `.gitleaks.toml`）；接著 staged 檔案含 `app/` 時跑
/// `dart run tool/check.dart --quick`；沒有 `app/`、但有文件或票時跑
/// `python3 scripts/docs_check.py`；只改舊版時都不跑。在暫存 repo 裡用真的
/// `git commit` 驗證，兩支檢查都換成留下記號的替身。
void main() {
  final hook = File('../.githooks/pre-commit');
  late Directory repo;

  // 這支測試可能在 pre-commit 裡被跑到；那時 git 會設 GIT_DIR、
  // GIT_INDEX_FILE 等變數，繼承下去就會改到真正的 repo。
  final env = {
    for (final MapEntry(:key, :value) in Platform.environment.entries)
      if (!key.startsWith('GIT_')) key: value,
    'GIT_CONFIG_NOSYSTEM': '1',
    'GIT_CONFIG_GLOBAL': '/dev/null',
  };

  ProcessResult git(List<String> args) => Process.runSync(
    'git',
    ['-c', 'user.name=t', '-c', 'user.email=t@example.invalid', ...args],
    workingDirectory: repo.path,
    environment: env,
    includeParentEnvironment: false,
  );

  void write(String path, String content) => File('${repo.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  File marker() => File('${repo.path}/check-ran');

  late Directory fakeBin;
  final realPath = env['PATH']!;

  setUp(() {
    repo = Directory.systemTemp.createTempSync('fmp_hook_');
    final (bin, path) = fakeIdPath(realPath);
    fakeBin = bin;
    env['PATH'] = path;
    git(['init', '-q']);
    write('.githooks/pre-commit', hook.readAsStringSync());
    Process.runSync('chmod', ['+x', '${repo.path}/.githooks/pre-commit']);
    git(['config', 'core.hooksPath', '.githooks']);
    for (final config in [
      '.gitleaks.toml',
      '.gitleaks-report.tmpl',
      'scripts/gitleaks_config.sh',
    ]) {
      write(config, File('../$config').readAsStringSync());
    }
    write('app/tool/check.dart', '''
import 'dart:io';
void main(List<String> args) {
  // git 給 hook 的 GIT_DIR 等變數會讓 flutter 讀錯自己的 SDK 版本。
  final leaked = Platform.environment.keys.where((k) => k.startsWith('GIT_'));
  File('../check-ran').writeAsStringSync([...args, ...leaked].join(' '));
  exit(Platform.environment['CHECK_FAILS'] == '1' ? 1 : 0);
}
''');
    write('README.md', 'x\n');
    git(['add', '-A']);
    git(['commit', '-q', '--no-verify', '-m', 'init']);
  });

  tearDown(() {
    repo.deleteSync(recursive: true);
    fakeBin.deleteSync(recursive: true);
  });

  test('a commit touching app/ runs the quick gate', () {
    write('app/lib/main.dart', 'void main() {}\n');
    git(['add', 'app/lib/main.dart']);
    final result = git(['commit', '-q', '-m', 'app change']);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(marker().readAsStringSync(), '--quick');
  });

  test('a failing quick gate blocks the commit', () {
    env['CHECK_FAILS'] = '1';
    addTearDown(() => env.remove('CHECK_FAILS'));
    write('app/lib/main.dart', 'void main() {}\n');
    git(['add', 'app/lib/main.dart']);
    expect(git(['commit', '-q', '-m', 'app change']).exitCode, isNot(0));
    expect(
      git(['log', '--oneline']).stdout.toString().trim().split('\n'),
      hasLength(1),
    );
  });

  test('moving a file out of app/ also runs it', () {
    write('app/lib/moved.dart', 'void main() {}\n' * 20);
    git(['add', '-A']);
    git(['commit', '-q', '--no-verify', '-m', 'add']);
    git(['mv', 'app/lib/moved.dart', 'moved.dart']);
    final result = git(['commit', '-q', '-m', 'move out of app']);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(marker().existsSync(), isTrue);
  });

  File docsMarker() => File('${repo.path}/docs-check-ran');

  /// 文件檢查的替身：留下記號，`DOCS_FAIL` 存在時失敗。
  void fakeDocsCheck() {
    write('scripts/docs_check.py', '''
import os, sys
open("docs-check-ran", "w").write(" ".join(k for k in os.environ if k.startswith("GIT_")))
sys.exit(1 if os.path.exists("DOCS_FAIL") else 0)
''');
    git(['add', '-A']);
    git(['commit', '-q', '--no-verify', '-m', 'add the docs check']);
  }

  test('a commit touching only the legacy app skips both checks', () {
    fakeDocsCheck();
    write('lib/main.dart', 'void main() {}\n');
    write('application/notes.md', 'not app/\n');
    write('documents/notes.md', 'not docs/\n');
    git(['add', '-A']);
    final result = git(['commit', '-q', '-m', 'legacy change']);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(marker().existsSync(), isFalse);
    expect(docsMarker().existsSync(), isFalse);
  });

  for (final path in [
    'docs/STATUS.md',
    'docs/tickets/001-x.md',
    'AGENTS.md',
    'docs/ARCHITECTURE.md',
  ]) {
    test('a commit touching $path runs only the docs check', () {
      fakeDocsCheck();
      write(path, '# x\n');
      git(['add', '-A']);
      final result = git(['commit', '-q', '-m', 'docs change']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(marker().existsSync(), isFalse);
      // 檢查裡的 git 指令不能繼承 hook 的 GIT_* 變數。
      expect(docsMarker().readAsStringSync(), isEmpty);
    });
  }

  test('a failing docs check blocks the commit', () {
    fakeDocsCheck();
    write('DOCS_FAIL', '');
    write('docs/STATUS.md', '# 進度\n');
    git(['add', 'docs/STATUS.md']);
    expect(git(['commit', '-q', '-m', 'docs change']).exitCode, isNot(0));
    expect(
      git(['log', '--oneline']).stdout.toString().trim().split('\n'),
      hasLength(2),
    );
  });

  // 在執行時才接起來：寫成整段的話，這個檔自己就過不了掃描。
  final fakeToken = ['ghp', 'R7kq2mXv9TzL4bNc8WdY1sFh6JgP3aQe5uVo'].join('_');

  int commits() =>
      git(['log', '--oneline']).stdout.toString().trim().split('\n').length;

  test('a staged token blocks even a legacy-only commit, without printing '
      'it; removing it lets the commit through', () {
    write('lib/main.dart', "const token = '$fakeToken';\n");
    git(['add', '-A']);
    final blocked = git(['commit', '-q', '-m', 'leak']);
    final output = '${blocked.stdout}${blocked.stderr}';
    expect(blocked.exitCode, isNot(0), reason: output);
    expect(output, allOf(contains('github-pat'), contains('lib/main.dart')));
    expect(output, isNot(contains(fakeToken)));
    expect(commits(), 1);

    write('lib/main.dart', 'void main() {}\n');
    git(['add', '-A']);
    final passed = git(['commit', '-q', '-m', 'clean']);
    expect(passed.exitCode, 0, reason: '${passed.stdout}${passed.stderr}');
    expect(commits(), 2);
  });

  // `git commit <路徑>` 與 `-a` 用暫時的 index，只有 GIT_INDEX_FILE 指得到。
  test('committing a path directly is scanned too', () {
    write('lib/main.dart', 'void main() {}\n');
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'add']);
    write('lib/main.dart', "const token = '$fakeToken';\n");

    expect(git(['commit', '-q', '-m', 'leak', 'lib/main.dart']).exitCode, 1);
    expect(git(['commit', '-q', '-a', '-m', 'leak']).exitCode, 1);
    expect(commits(), 2);
  });

  // 輸出只能有規則、檔案、行號：同一行的其他憑證不能從前後文露出來。子目錄、
  // `-a` 與 linked worktree 都要找得到 `.gitleaks-report.tmpl`。
  test('the hook prints rule, file and line only, from a subdirectory, with '
      '-a and in a linked worktree', () {
    final line = [
      for (final c in fakeCredentials) '"${c.constant}":"${c.value}"',
    ].join(',');
    write('lib/leak.json', '{}\n');
    write('lib/sub/keep.txt', 'x\n');
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'add']);
    final main = repo;
    final linked = Directory('${main.path}-linked');
    addTearDown(() {
      if (linked.existsSync()) linked.deleteSync(recursive: true);
    });
    expect(git(['worktree', 'add', '-q', linked.path]).exitCode, 0);

    ProcessResult commitFrom(Directory dir, List<String> args) =>
        Process.runSync(
          'git',
          [
            '-c',
            'user.name=someone',
            '-c',
            'user.email=someone@example.invalid',
            'commit',
            '-m',
            'leak',
            ...args,
          ],
          workingDirectory: dir.path,
          environment: env,
          includeParentEnvironment: false,
        );

    for (final root in [main, linked]) {
      File('${root.path}/lib/leak.json').writeAsStringSync('{$line}\n');
      for (final (dir, args) in [
        (root, ['-a']),
        (Directory('${root.path}/lib/sub'), ['-a']),
      ]) {
        final result = commitFrom(dir, args);
        final output = '${result.stdout}${result.stderr}';
        expect(result.exitCode, 1, reason: output);
        expect(output, contains('netease-music-u lib/leak.json:1'));
        expect(
          leakedFragments(output, fakeCredentials.map((c) => c.value)),
          isEmpty,
        );
        expect(output, isNot(contains('example.invalid')));
      }
    }
  });

  // 音源的公開請求簽名與遮過的值要能提交（AGENTS.md〈公開 repo〉）。
  test('public request signatures and masked values are not secrets', () {
    write(
      'docs-sample.txt',
      'https://api.bilibili.com/x/web-interface/wbi/search/type'
          '?wts=1767000000&w_rid=3f2a9c1d8e7b6a5f4c3d2e1f0a9b8c7d\n'
          '{"token": "***", "cookie": "SESSDATA=***"}\n',
    );
    git(['add', '-A']);
    final result = git(['commit', '-q', '-m', 'fixture']);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });

  // 只改 docs/ 或 scripts/ 的 commit 也要擋：掃描排在分流之前。
  for (final file in ['docs/evidence/note.md', 'scripts/x.sh', 'lib/a.dart']) {
    test('a home path or user name added to $file blocks the commit with file '
        'and line only', () {
      for (final MapEntry(key: name, value: line) in localLines.entries) {
        write(file, 'first\n$line\n');
        git(['add', '-A']);
        final result = git(['commit', '-q', '-m', 'leak']);
        final output = '${result.stdout}${result.stderr}';
        expect(result.exitCode, isNot(0), reason: name);
        expect(output, contains('$file:2'), reason: name);
        expect(output, isNot(contains(line)), reason: name);
      }
      expect(commits(), 1);
    });
  }

  test('placeholders and words that only contain the name pass', () {
    write('lib/a.md', '${placeholderLines.join('\n')}\n');
    git(['add', '-A']);
    final result = git(['commit', '-q', '-m', 'placeholders']);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });

  test('an old line with a path does not block an unrelated change', () {
    write('lib/a.md', '${localLines['a macOS path']}\n');
    git(['add', '-A']);
    git(['commit', '-q', '--no-verify', '-m', 'old']);
    write('lib/a.md', '${localLines['a macOS path']}\nnew line\n');
    git(['add', '-A']);
    final result = git(['commit', '-q', '-m', 'new']);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });

  group('the temporary config holding the user name', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('fmp_hook_tmp_');
      env['TMPDIR'] = temp.path;
      write('lib/main.dart', 'void main() {}\n');
      git(['add', '-A']);
    });
    tearDown(() {
      env.remove('TMPDIR');
      temp.deleteSync(recursive: true);
    });

    test('a broken config blocks the commit without printing the name', () {
      final config = File('${repo.path}/.gitleaks.toml');
      config.writeAsStringSync('[[rules\n', mode: FileMode.append);

      final result = git(['commit', '-q', '-m', 'broken config']);
      final output = '${result.stdout}${result.stderr}';
      expect(result.exitCode, isNot(0), reason: output);
      expect(output, contains('toml'));
      expect(output, isNot(contains('($fakeUser)')));
      expect(output, isNot(contains('local-user-name')));
      expect(temp.listSync(), isEmpty);
    });

    test('is removed after a commit', () {
      final result = git(['commit', '-q', '-m', 'clean']);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(temp.listSync(), isEmpty);
    });

    test('is removed when the hook is interrupted', () {
      // 假的 gitleaks 對 hook 送 TERM，再裝作掃過了。
      File('${fakeBin.path}/gitleaks').writeAsStringSync(
        '#!/bin/sh\necho ran > "\$TMPDIR.ran"\nkill -TERM \$PPID\n',
      );
      Process.runSync('chmod', ['+x', '${fakeBin.path}/gitleaks']);
      final ran = File('${temp.path}.ran');
      addTearDown(() => ran.existsSync() ? ran.deleteSync() : null);

      expect(git(['commit', '-q', '-m', 'interrupted']).exitCode, isNot(0));
      expect(ran.existsSync(), isTrue);
      expect(commits(), 1);
      expect(temp.listSync(), isEmpty);
    });
  });

  test('without gitleaks the commit fails and says how to install it', () {
    final path = env['PATH']!;
    env['PATH'] = '/usr/bin:/bin';
    addTearDown(() => env['PATH'] = path);
    write('lib/main.dart', 'void main() {}\n');
    git(['add', '-A']);

    final result = git(['commit', '-q', '-m', 'legacy change']);
    expect(result.exitCode, isNot(0));
    expect('${result.stderr}', contains('brew install gitleaks'));
    expect(commits(), 1);
  });
}
