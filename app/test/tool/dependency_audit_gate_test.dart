import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/dependency_audit_gate.dart';
import '../../tool/src/steps.dart';

/// 完整版閘門的依賴漏洞掃描（docs/development.md〈開發環境與閘門〉）：用 osv-scanner
/// 一次掃 `app/pubspec.lock` 與 `app/plugins/package-lock.json`，並套用
/// `app/osv-scanner.toml`。單元測試預設零聯網，外部指令換成假的。
void main() {
  late Directory app;
  late _FakeShell shell;
  final out = StringBuffer();

  void write(String path, String content) => File('${app.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  Future<bool> runStep() =>
      dependencyAuditStep(app: app, shell: shell, out: out).run();

  setUp(() {
    out.clear();
    app = Directory.systemTemp.createTempSync('fmp_dep_audit_');
    shell = _FakeShell();
    write('pubspec.lock', 'packages: {}\n');
    write('plugins/package-lock.json', '{"lockfileVersion": 3}\n');
    write('osv-scanner.toml', '# config\n');
  });
  tearDown(() => app.deleteSync(recursive: true));

  test(
    'scans both lockfiles with the config file and passes on exit 0',
    () async {
      expect(await runStep(), isTrue);
      expect(shell.ran, [
        'osv-scanner scan source --config osv-scanner.toml '
            '--lockfile pubspec.lock --lockfile plugins/package-lock.json',
      ]);
      expect(shell.workingDirectories.single.path, app.path);
    },
  );

  test('omits --config when osv-scanner.toml is absent', () async {
    File('${app.path}/osv-scanner.toml').deleteSync();

    expect(await runStep(), isTrue);
    expect(shell.ran, [
      'osv-scanner scan source --lockfile pubspec.lock '
          '--lockfile plugins/package-lock.json',
    ]);
  });

  test('fails when osv-scanner reports vulnerabilities (exit 1)', () async {
    shell.exitCode = 1;

    expect(await runStep(), isFalse);
  });

  test('fails when osv-scanner reports a scan error (exit 127)', () async {
    shell.exitCode = 127;

    expect(await runStep(), isFalse);
  });

  test(
    'fails before invoking osv-scanner when a lockfile is missing',
    () async {
      File('${app.path}/plugins/package-lock.json').deleteSync();

      expect(await runStep(), isFalse);
      expect(shell.ran, isEmpty);
      expect(out.toString(), contains('plugins/package-lock.json'));
    },
  );

  test('without osv-scanner it fails and says how to install it', () async {
    shell.missing = true;

    expect(await runStep(), isFalse);
    expect(out.toString(), contains('brew install osv-scanner'));
  });

  group('app/osv-scanner.toml ignore rules', () {
    test('every IgnoredVulns entry in the repo config has id, reason and '
        'effectiveUntil', () {
      final file = File(osvScannerConfig);
      expect(file.existsSync(), isTrue);
      final entries = parseIgnoredVulns(file.readAsStringSync());
      for (final entry in entries) {
        expect(
          entry['id'],
          isNotEmpty,
          reason: 'each [[IgnoredVulns]] entry needs a vulnerability id',
        );
        expect(
          entry['reason'],
          isNotEmpty,
          reason:
              '${entry['id']} must explain why the vulnerability is ignored',
        );
        expect(
          entry['effectiveUntil'],
          matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
          reason:
              '${entry['id']} must set an effectiveUntil expiry date '
              '(YYYY-MM-DD)',
        );
      }
    });

    test('the repo config skips no package with PackageOverrides', () {
      final toml = File(osvScannerConfig).readAsStringSync();
      expect(
        packageOverrideLines(toml),
        isEmpty,
        reason:
            '$osvScannerConfig must not use [[PackageOverrides]]: it skips a '
            'whole package without saying why or until when. Ignore each '
            'vulnerability with [[IgnoredVulns]] instead, with id, reason and '
            'effectiveUntil',
      );
    });

    test('PackageOverrides is found however TOML spells it', () {
      for (final toml in [
        '[[PackageOverrides]]\nname = "a"\nignore = true\n',
        '  [[ "packageoverrides" ]] # comment\nvulnerability.ignore = true\n',
        'PackageOverrides = [{ name = "a", ignore = true }]\n',
      ]) {
        expect(packageOverrideLines(toml), hasLength(1), reason: toml);
      }
      expect(
        packageOverrideLines(
          '# [[PackageOverrides]]\n'
          '[[IgnoredVulns]]\n'
          'reason = "PackageOverrides is not allowed"\n',
        ),
        isEmpty,
      );
    });

    test('parser extracts fields and ignores comments and other tables', () {
      const toml = '''
# top comment
[[IgnoredVulns]]
id = "GHSA-aaaa-bbbb-cccc"
effectiveUntil = 2027-06-30 # inline comment
reason = "Not reachable in our app"

[[PackageOverrides]]
name = "something"
ignore = true

[[IgnoredVulns]]
id = 'GHSA-1111-2222-3333'
reason = "Waiting for upstream fix"
''';
      expect(parseIgnoredVulns(toml), [
        {
          'id': 'GHSA-aaaa-bbbb-cccc',
          'effectiveUntil': '2027-06-30',
          'reason': 'Not reachable in our app',
        },
        {'id': 'GHSA-1111-2222-3333', 'reason': 'Waiting for upstream fix'},
      ]);
    });
  });
}

/// `osv-scanner.toml` 裡開 `PackageOverrides` 的那幾行：表頭，或行內陣列的鍵。
/// osv-scanner 認鍵名不分大小寫。
List<String> packageOverrideLines(String toml) {
  final opening = RegExp(
    r'''^(\[\[?\s*["']?PackageOverrides\b|["']?PackageOverrides["']?\s*=)''',
    caseSensitive: false,
  );
  return [
    for (final line in const LineSplitter().convert(toml))
      if (opening.hasMatch(_stripTomlComment(line).trim())) line,
  ];
}

/// 讀出 `osv-scanner.toml` 裡的 `[[IgnoredVulns]]` 區塊。
List<Map<String, String>> parseIgnoredVulns(String toml) {
  final entries = <Map<String, String>>[];
  Map<String, String>? current;

  for (final rawLine in const LineSplitter().convert(toml)) {
    final line = _stripTomlComment(rawLine).trim();
    if (line.isEmpty) continue;
    if (line.startsWith('[')) {
      if (line == '[[IgnoredVulns]]') {
        current = <String, String>{};
        entries.add(current);
      } else {
        current = null;
      }
      continue;
    }
    if (current == null) continue;
    final match = RegExp(r'^([A-Za-z0-9_]+)\s*=\s*(.+)$').firstMatch(line);
    if (match == null) continue;
    current[match.group(1)!] = _unquoteToml(match.group(2)!.trim());
  }
  return entries;
}

String _stripTomlComment(String line) {
  String? quote;
  var escaped = false;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (quote != null) {
      if (quote == '"' && ch == r'\' && !escaped) {
        escaped = true;
        continue;
      }
      if (ch == quote && !escaped) quote = null;
      escaped = false;
    } else if (ch == '"' || ch == "'") {
      quote = ch;
    } else if (ch == '#') {
      return line.substring(0, i);
    }
  }
  return line;
}

String _unquoteToml(String value) {
  if (value.length >= 2 &&
      ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'")))) {
    return value.substring(1, value.length - 1);
  }
  return value;
}

class _FakeShell implements Shell {
  final ran = <String>[];
  final workingDirectories = <Directory>[];
  int exitCode = 0;
  bool missing = false;

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory workingDirectory,
  }) async {
    if (missing) {
      throw ProcessException(executable, arguments, 'not found', 2);
    }
    ran.add([executable, ...arguments].join(' '));
    workingDirectories.add(workingDirectory);
    return exitCode;
  }

  @override
  Future<String> capture(
    String executable,
    List<String> arguments, {
    required Directory workingDirectory,
  }) => throw UnimplementedError();
}
