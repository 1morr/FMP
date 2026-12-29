import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `.github/dependabot.yml` 新版條目（`/app` 與 `/app/plugins`）的靜態守門：
///
/// Dependabot 依版號位置分類，對 0.x 套件會把 `0.9 -> 0.10` 當作 *minor*，
/// 但 pub 與 npm semver 都把它當作破壞性變更。因此 `/app`（pub）與
/// `/app/plugins`（npm）的 minor-and-patch 群組必須排除所有仍在 0.x 的直接
/// 依賴；新增 0.x 依賴卻忘了排除、或排除清單留著已升上 1.0 的套件，都會紅。
void main() {
  group('dependabot config for new app', () {
    late List<DependabotUpdate> updates;
    late Set<String> zeroPub;
    late Set<String> zeroNpm;

    setUp(() {
      updates = parseDependabotUpdates(
        File('../.github/dependabot.yml').readAsStringSync(),
      );
      zeroPub = zeroVersionPubDependencies(
        File('pubspec.yaml').readAsStringSync(),
      );
      zeroNpm = zeroVersionNpmDependencies(
        File('plugins/package.json').readAsStringSync(),
      );
    });

    test('/app (pub) runs weekly with version updates enabled', () {
      final entry = findUpdate(updates, ecosystem: 'pub', directory: '/app');
      expect(entry, isNotNull, reason: 'missing /app pub entry');
      expect(entry!.interval, 'weekly');
      expect(entry.openPullRequestsLimit, isNot(0));
    });

    test('/app (pub) excludes every 0.x direct dependency from the '
        'minor-and-patch group', () {
      final entry = findUpdate(updates, ecosystem: 'pub', directory: '/app')!;
      final group = minorAndPatchGroup(entry);
      expect(group, isNotNull, reason: 'missing minor-and-patch group in /app');
      expect(group!.patterns, contains('*'));
      // 解析本身要有作用 —— 格式改變時兩個集合都會變空。
      expect(zeroPub, isNotEmpty);
      expect(
        zeroPub.difference(group.excludePatterns),
        isEmpty,
        reason:
            'a 0.x direct dependency in app/pubspec.yaml would be grouped as '
            'minor; add it to /app exclude-patterns so its bump arrives as its '
            'own PR',
      );
    });

    test('/app (pub) has no stale exclusion for a non-0.x dependency', () {
      final entry = findUpdate(updates, ecosystem: 'pub', directory: '/app')!;
      final group = minorAndPatchGroup(entry)!;
      expect(
        group.excludePatterns.difference(zeroPub),
        isEmpty,
        reason:
            'this dependency is no longer 0.x (or no longer a direct '
            'dependency in app/pubspec.yaml); drop it from /app '
            'exclude-patterns',
      );
    });

    test('/app/plugins (npm) runs weekly with version updates enabled', () {
      final entry = findUpdate(
        updates,
        ecosystem: 'npm',
        directory: '/app/plugins',
      );
      expect(entry, isNotNull, reason: 'missing /app/plugins npm entry');
      expect(entry!.interval, 'weekly');
      expect(entry.openPullRequestsLimit, isNot(0));
    });

    test('/app/plugins (npm) excludes every 0.x direct dependency from the '
        'minor-and-patch group', () {
      final entry = findUpdate(
        updates,
        ecosystem: 'npm',
        directory: '/app/plugins',
      )!;
      final group = minorAndPatchGroup(entry);
      expect(
        group,
        isNotNull,
        reason: 'missing minor-and-patch group in /app/plugins',
      );
      expect(group!.patterns, contains('*'));
      expect(zeroNpm, isNotEmpty);
      expect(
        zeroNpm.difference(group.excludePatterns),
        isEmpty,
        reason:
            'a 0.x direct dependency in app/plugins/package.json would be '
            'grouped as minor; add it to /app/plugins exclude-patterns',
      );
      expect(
        group.excludePatterns.difference(zeroNpm),
        isEmpty,
        reason:
            'this npm dependency is no longer 0.x (or no longer a direct '
            'dependency in app/plugins/package.json); drop it from '
            '/app/plugins exclude-patterns',
      );
    });
  });

  group('parsers and mutation checks', () {
    test('scoping to /app catches a missing 0.x dep even when / has it', () {
      const config = '''
version: 2
updates:
  - package-ecosystem: 'pub'
    directory: '/'
    schedule:
      interval: 'weekly'
    open-pull-requests-limit: 0
    groups:
      pub-minor-and-patch:
        patterns: ['*']
        exclude-patterns:
          - 'audio_service'
          - 'just_audio'
        update-types: ['minor', 'patch']

  - package-ecosystem: 'pub'
    directory: '/app'
    schedule:
      interval: 'weekly'
    groups:
      pub-minor-and-patch:
        patterns: ['*']
        exclude-patterns:
          - 'audio_service'
        update-types: ['minor', 'patch']
''';
      final parsed = parseDependabotUpdates(config);
      final appEntry = findUpdate(parsed, ecosystem: 'pub', directory: '/app')!;
      final excluded = minorAndPatchGroup(appEntry)!.excludePatterns;

      expect({'audio_service', 'just_audio'}.difference(excluded), {
        'just_audio',
      });
    });

    test('pubspec parser reads 0.x constraints and skips sdk/hosted/1.x+', () {
      const pubspec = '''
environment:
  sdk: ^3.13.4

dependencies:
  flutter:
    sdk: flutter
  dio: ^5.11.1
  just_audio: ^0.10.6 # inline comment
  exact_zero: 0.4.0
  range_zero: '>=0.2.0 <0.3.0'
  hosted_pkg:
    hosted: https://example.test

dev_dependencies:
  dev_zero: ^0.1.2
  analyzer: ^14.7.0

flutter:
  uses-material-design: true
''';
      expect(zeroVersionPubDependencies(pubspec), {
        'just_audio',
        'exact_zero',
        'range_zero',
        'dev_zero',
      });
    });

    test('pubspec parser reads a 0.x version written on its own line', () {
      const pubspec = '''
dependencies:
  flutter:
    sdk: flutter
  block_zero:
    version: ^0.3.0
  hosted_zero:
    hosted: https://example.test
    version: '>=0.2.0 <0.3.0' # inline comment
  hosted_map_zero:
    hosted:
      name: other_name
      url: https://example.test

    # the version comes last
    version: 0.4.0
  block_one:
    version: ^1.0.0
  local_path:
    path: ../local
  from_git:
    git:
      url: https://example.test/repo.git
      ref: v0.1.0

dev_dependencies:
  dev_block_zero:
    version: "^0.1.2"
''';
      expect(zeroVersionPubDependencies(pubspec), {
        'block_zero',
        'hosted_zero',
        'hosted_map_zero',
        'dev_block_zero',
      });
    });

    test('package.json parser reads 0.x constraints from deps and devDeps', () {
      const pkg = '''
{
  "dependencies": {
    "a": "^0.5.1",
    "b": "1.0.0"
  },
  "devDependencies": {
    "esbuild": "0.28.2",
    "tilde-zero": "~0.9.0",
    "typescript": "7.0.2"
  }
}
''';
      expect(zeroVersionNpmDependencies(pkg), {'a', 'esbuild', 'tilde-zero'});
    });

    test('dependabot parser handles block lists and unquoted scalars', () {
      const config = '''
version: 2
updates:
  - package-ecosystem: npm
    directory: "/app/plugins"
    schedule:
      interval: weekly
    groups:
      npm-minor-and-patch:
        patterns:
          - "*"
        exclude-patterns:
          - esbuild
        update-types:
          - minor
          - patch
''';
      final parsed = parseDependabotUpdates(config);
      final entry = findUpdate(
        parsed,
        ecosystem: 'npm',
        directory: '/app/plugins',
      )!;
      expect(entry.interval, 'weekly');
      expect(entry.openPullRequestsLimit, isNull);
      final group = minorAndPatchGroup(entry)!;
      expect(group.patterns, {'*'});
      expect(group.excludePatterns, {'esbuild'});
      expect(group.updateTypes, {'minor', 'patch'});
    });
  });
}

class DependabotUpdate {
  DependabotUpdate({
    required this.ecosystem,
    required this.directory,
    required this.interval,
    required this.openPullRequestsLimit,
    required this.groups,
  });

  final String ecosystem;
  final String directory;
  final String? interval;
  final int? openPullRequestsLimit;
  final Map<String, DependabotGroup> groups;
}

class DependabotGroup {
  final Set<String> patterns = <String>{};
  final Set<String> excludePatterns = <String>{};
  final Set<String> updateTypes = <String>{};
}

DependabotUpdate? findUpdate(
  List<DependabotUpdate> updates, {
  required String ecosystem,
  required String directory,
}) {
  for (final update in updates) {
    if (update.ecosystem == ecosystem && update.directory == directory) {
      return update;
    }
  }
  return null;
}

DependabotGroup? minorAndPatchGroup(DependabotUpdate update) {
  for (final group in update.groups.values) {
    if (group.updateTypes.contains('minor') &&
        group.updateTypes.contains('patch')) {
      return group;
    }
  }
  return null;
}

/// `app/pubspec.yaml` 的 `dependencies:` / `dev_dependencies:` 裡版本仍在 0.x 的
/// 直接依賴。
Set<String> zeroVersionPubDependencies(String pubspec) {
  final names = <String>{};
  var inDependencies = false;
  // 版本寫在下面幾行時：目前是哪個套件、它直接子鍵的縮排。
  String? block;
  int? blockIndent;

  void add(String name, String constraint) {
    if (RegExp(r'^(?:\^|>=?)?0\.\d').hasMatch(_unquote(constraint.trim()))) {
      names.add(name);
    }
  }

  for (final rawLine in const LineSplitter().convert(pubspec)) {
    final line = _stripComment(rawLine).trimRight();
    if (line.isEmpty) continue;
    if (!line.startsWith(' ')) {
      inDependencies =
          line.startsWith('dependencies:') ||
          line.startsWith('dev_dependencies:');
      block = null;
      continue;
    }
    if (!inDependencies) continue;

    final match = RegExp(r'^  ([a-z0-9_]+):(.*)$').firstMatch(line);
    if (match != null) {
      final value = match.group(2)!;
      block = value.isEmpty ? match.group(1) : null;
      blockIndent = null;
      if (value.isNotEmpty) add(match.group(1)!, value);
      continue;
    }
    if (block == null) continue;
    final indent = line.length - line.trimLeft().length;
    // 只認直接子鍵；`hosted:`、`git:` 底下更深的鍵不是版本。
    if (indent != (blockIndent ??= indent)) continue;
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('version:')) {
      add(block, trimmed.substring('version:'.length));
    }
  }
  return names;
}

/// `app/plugins/package.json` 的 `dependencies` / `devDependencies` 裡版本仍在
/// 0.x 的直接依賴。
Set<String> zeroVersionNpmDependencies(String packageJson) {
  final decoded = jsonDecode(packageJson) as Map<String, dynamic>;
  final names = <String>{};
  for (final key in ['dependencies', 'devDependencies']) {
    final section = decoded[key];
    if (section is! Map<String, dynamic>) continue;
    for (final MapEntry(:key, :value) in section.entries) {
      if (value is String && RegExp(r'^(?:\^|~|>=?)?0\.\d').hasMatch(value)) {
        names.add(key);
      }
    }
  }
  return names;
}

/// 解析 `.github/dependabot.yml` 的 `updates:` 條目。
List<DependabotUpdate> parseDependabotUpdates(String config) {
  final updates = <DependabotUpdate>[];
  String? ecosystem;
  String? directory;
  String? interval;
  int? openPrLimit;
  Map<String, DependabotGroup>? groups;

  String? section;
  int sectionIndent = -1;
  String? currentGroupName;
  int groupIndent = -1;
  Set<String>? activeList;
  int listKeyIndent = -1;

  void flush() {
    if (ecosystem != null && directory != null) {
      updates.add(
        DependabotUpdate(
          ecosystem: ecosystem!,
          directory: directory!,
          interval: interval,
          openPullRequestsLimit: openPrLimit,
          groups: groups ?? <String, DependabotGroup>{},
        ),
      );
    }
    ecosystem = null;
    directory = null;
    interval = null;
    openPrLimit = null;
    groups = null;
    section = null;
    sectionIndent = -1;
    currentGroupName = null;
    groupIndent = -1;
    activeList = null;
    listKeyIndent = -1;
  }

  for (final rawLine in const LineSplitter().convert(config)) {
    final line = _stripComment(rawLine).trimRight();
    if (line.trim().isEmpty) continue;
    final indent = line.length - line.trimLeft().length;
    final trimmed = line.trimLeft();

    if (trimmed.startsWith('- package-ecosystem:')) {
      flush();
      ecosystem = _unquote(
        trimmed.substring('- package-ecosystem:'.length).trim(),
      );
      groups = <String, DependabotGroup>{};
      continue;
    }
    if (ecosystem == null) continue;

    final list = activeList;
    if (list != null) {
      if (indent > listKeyIndent && trimmed.startsWith('- ')) {
        list.add(_unquote(trimmed.substring(2).trim()));
        continue;
      }
      activeList = null;
      listKeyIndent = -1;
    }

    if (section != null && indent <= sectionIndent) {
      section = null;
      sectionIndent = -1;
      currentGroupName = null;
      groupIndent = -1;
    }

    if (section == 'schedule') {
      if (trimmed.startsWith('interval:')) {
        interval = _unquote(trimmed.substring('interval:'.length).trim());
      }
      continue;
    }

    if (section == 'groups') {
      if (currentGroupName != null && indent <= groupIndent) {
        currentGroupName = null;
        groupIndent = -1;
      }
      if (currentGroupName == null) {
        if (trimmed.endsWith(':')) {
          final groupName = _unquote(
            trimmed.substring(0, trimmed.length - 1).trim(),
          );
          currentGroupName = groupName;
          groupIndent = indent;
          groups![groupName] = DependabotGroup();
        }
        continue;
      }
      final group = groups![currentGroupName]!;
      for (final (key, target) in [
        ('patterns:', group.patterns),
        ('exclude-patterns:', group.excludePatterns),
        ('update-types:', group.updateTypes),
      ]) {
        if (!trimmed.startsWith(key)) continue;
        final rest = trimmed.substring(key.length).trim();
        if (rest.isEmpty) {
          activeList = target;
          listKeyIndent = indent;
        } else if (rest.startsWith('[') && rest.endsWith(']')) {
          for (final item in rest.substring(1, rest.length - 1).split(',')) {
            final clean = _unquote(item.trim());
            if (clean.isNotEmpty) target.add(clean);
          }
        }
      }
      continue;
    }

    if (trimmed.startsWith('directory:')) {
      directory = _unquote(trimmed.substring('directory:'.length).trim());
    } else if (trimmed.startsWith('open-pull-requests-limit:')) {
      openPrLimit = int.tryParse(
        _unquote(trimmed.substring('open-pull-requests-limit:'.length).trim()),
      );
    } else if (trimmed == 'schedule:') {
      section = 'schedule';
      sectionIndent = indent;
    } else if (trimmed == 'groups:') {
      section = 'groups';
      sectionIndent = indent;
    }
  }
  flush();
  return updates;
}

String _stripComment(String line) {
  String? quote;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (quote != null) {
      if (ch == quote) quote = null;
    } else if (ch == '"' || ch == "'") {
      quote = ch;
    } else if (ch == '#') {
      return line.substring(0, i);
    }
  }
  return line;
}

String _unquote(String value) {
  if (value.length >= 2 &&
      ((value.startsWith("'") && value.endsWith("'")) ||
          (value.startsWith('"') && value.endsWith('"')))) {
    return value.substring(1, value.length - 1);
  }
  return value;
}
