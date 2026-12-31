import 'dart:async';
import 'dart:io';

/// 同一份資料庫檔，一次只有一個 App 能換掉它或備份它。
///
/// 鎖在 [_lockFile] 這個另外的檔上，不鎖資料庫：Windows 的鎖擋得住讀寫，而且開著的檔
/// 不能改名。行程結束或當掉，系統就放開；檔案留著不刪，刪了別人會鎖到另一個同名的檔。
abstract final class DatabaseLock {
  /// 這個行程拿著的。macOS、Linux 的鎖以行程為單位：自己再鎖一次照樣成功，而且先關檔的
  /// 會把鎖一起放掉。
  static final _mine = <String>{};

  static File _lockFile(File database) => File('${database.path}.lock');

  /// 拿到 [database] 的鎖才做 [action]。等超過 [patience] 就丟 [DatabaseBusy]。
  static Future<T> hold<T>(
    File database,
    Future<T> Function() action, {
    Duration patience = const Duration(seconds: 5),
  }) async {
    final path = _lockFile(database).absolute.path;
    final waited = Stopwatch()..start();
    while (!_mine.add(path)) {
      await _wait(waited, patience);
    }
    try {
      final file = await File(path).open(mode: FileMode.append);
      try {
        while (true) {
          try {
            await file.lock(FileLock.exclusive);
            break;
          } on FileSystemException {
            await _wait(waited, patience);
          }
        }
        return await action();
      } finally {
        // 關檔就放開。
        await file.close();
      }
    } finally {
      _mine.remove(path);
    }
  }

  static Future<void> _wait(Stopwatch waited, Duration patience) {
    if (waited.elapsed >= patience) throw const DatabaseBusy();
    return Future.delayed(const Duration(milliseconds: 20));
  }
}

/// 另一個 App 一直拿著資料庫的鎖。
class DatabaseBusy implements Exception {
  const DatabaseBusy();
}
