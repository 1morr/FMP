import 'dart:io';
import 'dart:isolate';

import 'package:fmp/data/database.dart';
import 'package:sqlite3/sqlite3.dart';

/// 開資料庫之前看到的檔案。
enum DatabaseFileState {
  /// 沒有檔，或是空的：第一次打開，或檔案不見了。
  absent,

  /// 檢查通過。
  healthy,

  /// 檔案本身壞了（[isCorruptDatabase]，或 `PRAGMA quick_check` 沒過）。
  damaged,
}

typedef DatabaseFileCheck = ({DatabaseFileState state, int version});

/// 檢查整個 [file]（`PRAGMA quick_check`），在另一個 isolate。其他原因開不了（權限、
/// 磁碟滿、被鎖住）就丟出去，不算壞。
///
/// 會先收拾上次當掉留下的 `-journal`，所以要開成可寫。
Future<DatabaseFileCheck> checkDatabaseFile(File file) async {
  final path = file.path;
  if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound ||
      FileSystemEntity.isFileSync(path) && file.lengthSync() == 0) {
    return (state: DatabaseFileState.absent, version: 0);
  }
  return Isolate.run(() => _check(path));
}

DatabaseFileCheck _check(String path) {
  Database? database;
  try {
    database = sqlite3.open(path, mode: OpenMode.readWrite)
      // 開著第二個 App 時等它寫完，不當成開不了。
      ..execute('PRAGMA busy_timeout = 2000');
    final version = database.userVersion;
    final result = database.select('PRAGMA quick_check(1)');
    return (
      state: result.single.values.single == 'ok'
          ? DatabaseFileState.healthy
          : DatabaseFileState.damaged,
      version: version,
    );
  } on SqliteException catch (error) {
    if (!isCorruptDatabase(error)) rethrow;
    return (state: DatabaseFileState.damaged, version: 0);
  } finally {
    database?.close();
  }
}

/// 一份備份。
class DatabaseBackup {
  const DatabaseBackup._(this.file, this.number, this.takenAt);

  final File file;

  /// 越大越新。新舊看它，不看 [takenAt]：系統時鐘會往回調。
  final int number;

  /// 什麼時候的資料。
  final DateTime takenAt;

  String get name => file.uri.pathSegments.last;

  static final _name = RegExp(
    r'^fmp-(\d{6,})-(\d{4})(\d\d)(\d\d)T(\d\d)(\d\d)(\d\d)Z\.sqlite$',
  );

  static DatabaseBackup? _of(File file) {
    final match = _name.firstMatch(file.uri.pathSegments.last);
    if (match == null) return null;
    final [number, year, month, day, hour, minute, second] = [
      for (var i = 1; i <= 7; i++) int.parse(match.group(i)!),
    ];
    return DatabaseBackup._(
      file,
      number,
      DateTime.utc(year, month, day, hour, minute, second),
    );
  }

  static String _nameOf(int number, DateTime takenAt) {
    final stamp = takenAt
        .toUtc()
        .toIso8601String()
        .replaceAll(RegExp(r'[-:]'), '')
        .split('.')
        .first;
    return 'fmp-${'$number'.padLeft(6, '0')}-${stamp}Z.sqlite';
  }
}

/// 資料庫在本機的備份（決定 0167），一份一個檔，放在 [directory]。
class DatabaseBackups {
  DatabaseBackups(this.directory, {this.keep = 7});

  final Directory directory;

  /// 最多留幾份。
  final int keep;

  /// 抓得回來的快取不備份；塞滿時有上百 MB。
  static const _caches = [
    'chart_snapshots',
    'chart_entries',
    'recommendation_snapshots',
    'recommendation_entries',
    'cached_playlists',
    'cached_playlist_tracks',
  ];

  static const _partial = '.partial';

  /// 有哪些備份，新的在前；沒有檢查內容。
  List<DatabaseBackup> list() {
    if (!directory.existsSync()) return const [];
    return [
      for (final file in directory.listSync().whereType<File>())
        ?DatabaseBackup._of(file),
    ]..sort((a, b) => b.number.compareTo(a.number));
  }

  /// 備份一次：[copy] 把資料庫複製到給它的檔，讀得到才算數、才刪掉最舊的。失敗就丟
  /// 出去，原本的備份都還在。
  Future<DatabaseBackup> take(
    Future<void> Function(File to) copy,
    DateTime at,
  ) async {
    await directory.create(recursive: true);
    // 上次做到一半留下的。
    for (final file in directory.listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (name.startsWith('fmp-') && name.contains('.sqlite$_partial')) {
        await file.delete();
      }
    }
    final before = list();
    final number = (before.firstOrNull?.number ?? 0) + 1;
    final target =
        '${directory.path}${Platform.pathSeparator}'
        '${DatabaseBackup._nameOf(number, at)}';
    final partial = File('$target$_partial');
    try {
      await copy(partial);
      final path = partial.path;
      await Isolate.run(() => _slim(path));
      final check = await checkDatabaseFile(partial);
      if (check.state != DatabaseFileState.healthy || check.version == 0) {
        throw const UnusableBackup();
      }
    } on Object {
      if (partial.existsSync()) await partial.delete();
      rethrow;
    }
    final made = DatabaseBackup._of(await partial.rename(target))!;
    for (final old in before.skip(keep - 1)) {
      await old.file.delete();
    }
    return made;
  }

  /// `VACUUM INTO` 不會把檔案確實寫進磁碟；這裡的 `VACUUM` 會。
  static void _slim(String path) {
    final database = sqlite3.open(path, mode: OpenMode.readWrite);
    try {
      for (final table in _caches) {
        final there = database.select(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
          [table],
        );
        if (there.isNotEmpty) database.execute('DELETE FROM $table');
      }
      database.execute('VACUUM');
    } finally {
      database.close();
    }
  }

  /// 把最近一份能用的複製成 [to]（蓋掉它）；都不能用是 null。[onUnusable] 收到略過的。
  /// 複製不了（磁碟滿）就丟出去。
  Future<DatabaseBackup?> restoreTo(
    File to, {
    void Function(DatabaseBackup backup)? onUnusable,
  }) async {
    for (final backup in list()) {
      await backup.file.copy(to.path);
      final check = await checkDatabaseFile(to);
      if (check.state == DatabaseFileState.healthy &&
          check.version > 0 &&
          check.version <= AppDatabase.version) {
        return backup;
      }
      onUnusable?.call(backup);
      await to.delete();
    }
    return null;
  }
}

/// 剛做好的備份讀不回來。
class UnusableBackup implements Exception {
  const UnusableBackup();
}

/// 還沒開 [database] 時（升級之前）把它複製成 [to]，在另一個 isolate。
Future<void> copyClosedDatabase(File database, File to) {
  final (from, target) = (database.path, to.path);
  return Isolate.run(() {
    final source = sqlite3.open(from, mode: OpenMode.readWrite);
    try {
      source
        ..execute('PRAGMA busy_timeout = 2000')
        ..execute('VACUUM INTO ?', [target]);
    } finally {
      source.close();
    }
  });
}
