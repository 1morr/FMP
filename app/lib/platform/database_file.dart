import 'dart:io';

import 'package:fmp/platform/app_data_directory.dart';

/// 資料庫檔案的位置：[data]（[appDataDirectory]）底下的 `fmp.sqlite`。
Future<File> databaseFile(Directory data) async {
  await data.create(recursive: true);
  return File('${data.path}${Platform.pathSeparator}fmp.sqlite');
}

/// 資料庫的備份放的目錄（決定 0167）：[database] 旁邊的 `backups/`。Android 的雲端
/// 備份排除它（`res/xml/backup_rules.xml`），改名要一起改。
Directory databaseBackupDirectory(File database) =>
    Directory('${database.parent.path}${Platform.pathSeparator}backups');

/// 讀不回來的資料另存的檔案：[database] 旁邊的
/// `<檔名>.unreadable-<UTC 時間，到秒>Z`，照 Firefox 把壞掉的 `places.sqlite`
/// 另存成 `.corrupt` 的慣例，留給之後查。已有同名的檔（同一秒內又另存一次）
/// 就接 `-2`、`-3`…，一定是沒人用的名字：SQLite 的 `VACUUM INTO` 遇到已存在
/// 的檔會把它當資料庫開。
File unreadableBackupFile(File database, DateTime now) {
  final stamp = now
      .toUtc()
      .toIso8601String()
      .replaceAll(RegExp(r'[-:]'), '')
      .split('.')
      .first;
  final base = '${database.path}.unreadable-${stamp}Z';
  var candidate = File(base);
  for (var n = 2; candidate.existsSync(); n++) {
    candidate = File('$base-$n');
  }
  return candidate;
}

/// [database] 另存過的壞檔，一份是一個名字對它和它的 `-journal` 這些。
Map<String, List<File>> _unreadableBackups(File database) {
  final start = '${database.uri.pathSegments.last}.unreadable-';
  final sets = <String, List<File>>{};
  for (final file in database.parent.listSync().whereType<File>()) {
    final name = file.uri.pathSegments.last;
    if (!name.startsWith(start)) continue;
    final main = name.replaceFirst(RegExp(r'-(wal|shm|journal)$'), '');
    sets.putIfAbsent(main, () => []).add(file);
  }
  return sets;
}

/// 有沒有另存過 [database] 的壞檔。
bool hasUnreadableBackup(File database) =>
    _unreadableBackups(database).isNotEmpty;

/// 另存的壞檔只留最近 [keep] 份，連同它們的 `-journal` 這些一起算；回傳刪掉的。
/// [latest] 是剛另存的那份，一定留著：系統時鐘往回調時，它的檔名不是最大的。
Future<List<File>> pruneUnreadableBackups(
  File database, {
  required File latest,
  int keep = 2,
}) async {
  final sets = _unreadableBackups(database)
    ..remove(latest.uri.pathSegments.last);
  final old = (sets.keys.toList()..sort()).reversed.skip(keep - 1);
  final removed = [for (final name in old) ...sets[name]!];
  for (final file in removed) {
    await file.delete();
  }
  return removed;
}

/// 還原時備份先複製成這個檔，檢查過才換上去。每次都是新的名字；[removeRestoring] 清掉
/// 上次斷電留下的。
File restoringFile(File database) => File(
  '${database.path}.restoring-$pid-${DateTime.now().microsecondsSinceEpoch}',
);

/// 清掉所有 [restoringFile]，連同 SQLite 在旁邊留下的。
Future<void> removeRestoring(File database) async {
  final start = '${database.uri.pathSegments.last}.restoring-';
  for (final file in database.parent.listSync().whereType<File>()) {
    if (file.uri.pathSegments.last.startsWith(start)) await file.delete();
  }
}
