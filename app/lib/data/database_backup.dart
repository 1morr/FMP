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
///
/// 比最小的一頁還短的不可能是資料庫。要自己擋：SQLite 把 1 位元組的檔當成新的空資料庫。
Future<DatabaseFileCheck> checkDatabaseFile(File file) async {
  final path = file.path;
  if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
    return (state: DatabaseFileState.absent, version: 0);
  }
  if (FileSystemEntity.isFileSync(path)) {
    final length = file.lengthSync();
    if (length == 0) return (state: DatabaseFileState.absent, version: 0);
    if (length < 512) return (state: DatabaseFileState.damaged, version: 0);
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

/// 資料庫在本機的備份（決定 0167），一份一個檔，放在 [directory]。[take] 與
/// [restoreTo] 要拿著 `DatabaseLock` 才能叫。
class DatabaseBackups {
  DatabaseBackups(this.directory, {this.keep = 7, this.warn});

  final Directory directory;

  /// 最多留幾份。
  final int keep;

  /// 收到不影響結果、但該記下來的事；只有檔名與錯誤碼。
  final void Function(String message)? warn;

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

  /// 備份一次：[copy] 把資料庫複製到給它的檔，讀得到才算數、才刪掉舊的。失敗就丟
  /// 出去，原本的備份都還在。
  ///
  /// 同一天、同一個 schema 版本只留新的這份：升級一直失敗時每次啟動都會備份，不能把
  /// 之前各天的擠掉。比這個 App 新的備份不刪，更新 App 之後才用得到。
  Future<DatabaseBackup> take(
    Future<void> Function(File to) copy,
    DateTime at,
  ) async {
    await directory.create(recursive: true);
    // 上次做到一半留下的。
    for (final file in directory.listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (name.startsWith('fmp-') && name.contains('.sqlite$_partial')) {
        await _delete(file);
      }
    }
    final before = list();
    final number = (before.firstOrNull?.number ?? 0) + 1;
    final target =
        '${directory.path}${Platform.pathSeparator}'
        '${DatabaseBackup._nameOf(number, at)}';
    final partial = File('$target$_partial');
    final int version;
    try {
      await copy(partial);
      final path = partial.path;
      await Isolate.run(() => _slim(path));
      final check = await checkDatabaseFile(partial);
      if (check.state != DatabaseFileState.healthy || check.version == 0) {
        throw const UnusableBackup();
      }
      version = check.version;
    } on Object {
      if (partial.existsSync()) await _delete(partial);
      rethrow;
    }
    final made = DatabaseBackup._of(await partial.rename(target))!;
    final again =
        before.isNotEmpty &&
        _sameDay(before.first.takenAt, at) &&
        _versionIn(before.first.file) == version;
    if (again) await _delete(before.removeAt(0).file);
    for (final old in before.skip(keep - 1)) {
      if ((_versionIn(old.file) ?? 0) > AppDatabase.version) continue;
      await _delete(old.file);
    }
    return made;
  }

  static bool _sameDay(DateTime a, DateTime b) {
    final (one, other) = (a.toLocal(), b.toLocal());
    return one.year == other.year &&
        one.month == other.month &&
        one.day == other.day;
  }

  /// 今天（[at]）已經有備份。
  bool hasOneOn(DateTime at) => switch (list().firstOrNull) {
    final last? => _sameDay(last.takenAt, at),
    null => false,
  };

  /// 檔頭記的 `user_version`（第 60 到 63 位元組），不開資料庫；讀不到是 null。
  static int? _versionIn(File file) {
    RandomAccessFile? open;
    try {
      open = file.openSync()..setPositionSync(60);
      final [a, b, c, d] = open.readSync(4);
      return a << 24 | b << 16 | c << 8 | d;
    } on Object {
      return null;
    } finally {
      open?.closeSync();
    }
  }

  /// 刪不掉只記下來：新的備份已經做好了。
  Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on FileSystemException catch (error) {
      warn?.call(
        'Could not delete ${file.uri.pathSegments.last} '
        '(${error.osError?.errorCode})',
      );
    }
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

  /// 把最近一份能用的複製成 [to]；每一份都壞了是 null。壞的、讀不到的、比這個 App 新的
  /// 都試前一份。
  ///
  /// 沒有能用的，但有些其實沒壞時不能當成沒有備份：有比較新的就丟 [NewerDatabase]，有
  /// 讀不到的就丟那個錯誤。寫不進 [to]（磁碟滿）也丟出去。
  Future<DatabaseBackup?> restoreTo(File to) async {
    var newer = false;
    UnreadableBackup? unreadable;
    for (final backup in list()) {
      try {
        await _copy(backup.file, to);
      } on UnreadableBackup catch (error) {
        unreadable ??= error;
        warn?.call('Could not read ${backup.name} (${error.code})');
        continue;
      }
      final check = await checkDatabaseFile(to);
      final healthy =
          check.state == DatabaseFileState.healthy && check.version > 0;
      if (healthy && check.version <= AppDatabase.version) return backup;
      newer |= healthy;
      warn?.call(
        'Skipped ${backup.name}: '
        '${healthy ? 'from a newer app (${check.version})' : 'damaged'}',
      );
      await to.delete();
    }
    if (newer) throw const NewerDatabase();
    if (unreadable != null) throw unreadable;
    return null;
  }

  /// 讀 [from] 出錯是 [UnreadableBackup]，寫 [to] 出錯照原樣丟。
  static Future<void> _copy(File from, File to) async {
    Future<T> reading<T>(Future<T> Function() read) async {
      try {
        return await read();
      } on FileSystemException catch (error) {
        throw UnreadableBackup(error.osError?.errorCode);
      }
    }

    final source = await reading(from.open);
    try {
      final target = await to.open(mode: FileMode.write);
      try {
        while (true) {
          final bytes = await reading(() => source.read(1 << 20));
          if (bytes.isEmpty) break;
          await target.writeFrom(bytes);
        }
        await target.flush();
      } finally {
        await target.close();
      }
    } finally {
      await source.close();
    }
  }
}

/// 資料是較新版本的 App 存的，這個 App 讀不懂；更新 App 就讀得到。
class NewerDatabase implements Exception {
  const NewerDatabase();
}

/// 備份的檔讀不到（權限、磁碟壞軌）；[code] 是系統的錯誤碼。
class UnreadableBackup implements Exception {
  const UnreadableBackup(this.code);

  final int? code;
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
