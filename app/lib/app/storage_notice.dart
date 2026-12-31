import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 啟動時資料庫出的狀況，提示層在啟動時提示一次（`ui/toast/`）。
sealed class StorageNotice {
  const StorageNotice();
}

/// 資料庫開不起來：這次什麼都不保存，App 照常能搜尋、播放。
class DatabaseUnavailable extends StorageNotice {
  const DatabaseUnavailable();
}

/// 資料是較新版本的 App 存的：這次什麼都不保存，更新 App 就讀得到。
class DatabaseFromNewerApp extends StorageNotice {
  const DatabaseFromNewerApp();
}

/// 上次的佇列讀不回來：讀不了的那份已另存，從空佇列開始。
class QueueUnreadable extends StorageNotice {
  const QueueUnreadable();
}

/// 資料庫檔壞了或不見了，用 [takenAt] 的備份還原（決定 0167）。
class DatabaseRestored extends StorageNotice {
  const DatabaseRestored(this.takenAt);

  final DateTime takenAt;
}

/// 資料庫檔壞了，一份能用的備份都沒有：從空的開始，壞掉的檔還留著。
class DatabaseReset extends StorageNotice {
  const DatabaseReset();
}

/// `main` 依 `openStorage` 的結果 override 進來；沒有狀況（含測試沒給）時
/// 是 null。
final storageNoticeProvider = Provider<StorageNotice?>((ref) => null);
