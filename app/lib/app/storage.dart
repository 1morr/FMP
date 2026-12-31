import 'dart:io';

import 'package:fmp/app/storage_notice.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/database_backup.dart';
import 'package:fmp/data/database_lock.dart';
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/data/playlist_store.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/playback/play_history.dart';

/// 啟動時開好的儲存：`main` 把五個值 override 進 `appDatabaseProvider`、
/// `savedQueueProvider`、`savedSettingsProvider`、`savedPlayHistoryProvider`、
/// [storageNoticeProvider]。
typedef Storage = ({
  AppDatabase? database,
  SavedQueue? saved,
  Map<String, String> settings,
  List<Track> recent,
  List<LocalPlaylist>? playlists,
  StorageNotice? notice,
});

Storage _withoutDatabase(StorageNotice notice) => (
  database: null,
  saved: null,
  settings: const {},
  recent: const [],
  playlists: null,
  notice: notice,
);

/// 開 [file] 上的資料庫、讀回上次的佇列與設定。設定讀不回來時用預設值、
/// 播放紀錄讀不回來時當成沒有，都不另存。讀不回來的資料不靜靜蓋掉，先另存
/// 成 [unreadableBackupFile]（[now] 決定檔名），照 Firefox 把壞掉的
/// `places.sqlite` 另存的慣例，只留最近兩份：
///
/// - 開之前先檢查整個檔（[checkDatabaseFile]）。壞了，或不見了而有備份：把它連同
///   `-wal`、`-shm`、`-journal` 改名成另存的檔，用最近一份能用的備份還原
///   （決定 0167），提示 [DatabaseRestored]；一份都不能用時開一個新的空資料庫，
///   提示 [DatabaseReset]。上次還原到一半斷電，檔案不見、只剩另存的壞檔時也提示。
/// - 資料是較新版本的 App 存的，或壞了而能用的備份都是：這次不保存，原本的檔不動，
///   提示 [DatabaseFromNewerApp]。
/// - 要升級：先備份一份。做不成就不升級，和開不了一樣。
/// - 檔案沒壞、存的佇列對不起來：整個資料庫複製成另存的檔（`VACUUM INTO`），
///   清掉存的佇列，從空佇列開始，提示 [QueueUnreadable]。
/// - 其他原因開不了（權限、磁碟滿、另一個 App 正在換這個檔），或另存、還原也失敗：這次不保存
///   （`database` 是 null），原本的檔不動，提示 [DatabaseUnavailable]。
///
/// 檔案是好的、版本也對就直接開；其他的先拿 [DatabaseLock]，拿到後從頭再看一次：
/// 可能已經被另一個 App 弄好了。
///
/// log 只寫原因（錯誤的型別、代碼與堆疊）、檔名與大小，不寫路徑與曲目等內容。
Future<Storage> openStorage(
  File file,
  Log log, {
  DateTime Function() now = DateTime.now,
}) async {
  try {
    try {
      final check = await checkDatabaseFile(file);
      if (check.state == DatabaseFileState.healthy &&
          check.version == AppDatabase.version) {
        return await _openAndRestore(file, log, now);
      }
    } catch (error) {
      // 可能剛好碰到另一個 App 正在換這個檔；下面拿到鎖再從頭看，還是一樣才算數。
      log.warning(
        'Opening the database without the lock failed '
        '(${describeDatabaseError(error)})',
      );
    }
    return await DatabaseLock.hold(file, () => _openAlone(file, log, now));
  } on NewerDatabase {
    log.error(
      'The database, or its only good backup, is from a newer app; nothing '
      'will be saved this time',
    );
    return _withoutDatabase(const DatabaseFromNewerApp());
  } catch (error, stackTrace) {
    log.error(
      'Opening the database failed; nothing will be saved this time (${describeDatabaseError(error)})',
      stackTrace: stackTrace,
    );
    return _withoutDatabase(const DatabaseUnavailable());
  }
}

/// 拿著鎖開 [file]：需要的話先還原，或先備份再升級。
Future<Storage> _openAlone(File file, Log log, DateTime Function() now) async {
  final backups = DatabaseBackups(
    databaseBackupDirectory(file),
    warn: log.warning,
  );
  final check = await checkDatabaseFile(file);
  switch (check.state) {
    case DatabaseFileState.damaged:
      log.error('The database file is corrupt');
      return _recover(file, backups, log, now);
    case DatabaseFileState.absent when backups.list().isNotEmpty:
      log.error('The database file is missing or empty, but has backups');
      return _recover(file, backups, log, now);
    case DatabaseFileState.absent when hasUnreadableBackup(file):
      log.error(
        'The database file is missing or empty, but a broken copy was kept',
      );
      return _recover(file, backups, log, now);
    case DatabaseFileState.absent:
      break;
    case DatabaseFileState.healthy when check.version > AppDatabase.version:
      throw const NewerDatabase();
    case DatabaseFileState.healthy
        when check.version > 0 && check.version < AppDatabase.version:
      final made = await backups.take(
        (to) => copyClosedDatabase(file, to),
        now(),
      );
      log.info(
        'Backed up the database before upgrading from version '
        '${check.version}: ${_describe(made.file)}',
      );
    case DatabaseFileState.healthy:
      break;
  }
  try {
    return await _openAndRestore(file, log, now);
  } catch (error, stackTrace) {
    if (!isCorruptDatabase(error)) rethrow;
    log.error(
      'The database file is corrupt (${describeDatabaseError(error)})',
      stackTrace: stackTrace,
    );
  }
  return _recover(file, backups, log, now);
}

/// 資料庫壞了或不見了：把它移開，換成最近一份能用的備份，沒有就開新的。要拿著鎖。
///
/// 先把備份複製好、檢查過才動原本的檔。兩次改名之間斷電的話檔案不見，下次啟動會再
/// 還原一次。
Future<Storage> _recover(
  File file,
  DatabaseBackups backups,
  Log log,
  DateTime Function() now,
) async {
  await removeRestoring(file);
  final restoring = restoringFile(file);
  final DatabaseBackup? backup;
  try {
    backup = await backups.restoreTo(restoring);
    await _moveAside(file, log, now);
    if (backup != null) await restoring.rename(file.path);
  } catch (_) {
    // 原本的檔還在原位（或下次再還原），複本不留。
    if (restoring.existsSync()) await restoring.delete();
    rethrow;
  }
  final storage = await _openAndRestore(file, log, now);
  if (backup == null) {
    log.warning('No usable backup; started a new database');
  } else {
    log.warning('Restored the database from ${_describe(backup.file)}');
  }
  return (
    database: storage.database,
    saved: storage.saved,
    settings: storage.settings,
    recent: storage.recent,
    playlists: storage.playlists,
    // 還原成功但連佇列都不能保存時，那件事比較要緊。
    notice: storage.database == null
        ? storage.notice
        : backup == null
        ? const DatabaseReset()
        : DatabaseRestored(backup.takenAt),
  );
}

/// 把壞掉的 [file] 連同附屬的檔改名留著，再刪掉太舊的。空的檔沒有東西可留，直接刪。
///
/// 改到一半失敗（Windows 上另一個 App 還開著它）就全部放回去：檔案是另一個 App 還在
/// 用的，不能只少了它的 `-journal`。
Future<void> _moveAside(File file, Log log, DateTime Function() now) async {
  final aside = unreadableBackupFile(file, now());
  final moved = <(File, String)>[];
  try {
    // 附屬的檔先移：留在原地的 `-journal` 會被套到還原的檔上。
    for (final suffix in const ['-wal', '-shm', '-journal', '']) {
      final part = File('${file.path}$suffix');
      if (!part.existsSync()) continue;
      if (suffix.isEmpty && part.lengthSync() == 0) {
        await part.delete();
        return;
      }
      moved.add((await part.rename('${aside.path}$suffix'), part.path));
    }
  } catch (_) {
    for (final (part, back) in moved.reversed) {
      await part.rename(back);
    }
    rethrow;
  }
  for (final (part, _) in moved) {
    log.warning('Moved the unusable database to ${_describe(part)}');
  }
  // 這次沒有留下壞檔時，舊的一份都不刪：其中可能有剛壞掉的那份。
  if (moved.any((m) => m.$2 == file.path)) await _prune(file, aside, log);
}

/// 舊的壞檔刪不掉不影響開檔。
Future<void> _prune(File file, File latest, Log log) async {
  try {
    for (final old in await pruneUnreadableBackups(file, latest: latest)) {
      log.info('Deleted an old unreadable copy: ${_name(old)}');
    }
  } on FileSystemException catch (error) {
    log.warning(
      'Deleting old unreadable copies failed '
      '(${error.osError?.errorCode})',
    );
  }
}

/// 開資料庫並讀回佇列；資料庫壞了或開不了就關掉它、丟出去。
Future<Storage> _openAndRestore(
  File file,
  Log log,
  DateTime Function() now,
) async {
  final database = await _open(file, log);
  try {
    return await _restore(database, file, log, now);
  } catch (_) {
    await _closeQuietly(database);
    rethrow;
  }
}

/// 開在 [file] 上，查一次讓它真的開起來（建立或升級跑完）；開不了就關掉、
/// 丟出去。
Future<AppDatabase> _open(File file, Log log) async {
  final database = AppDatabase.open(file);
  try {
    final version = await database.storedSchemaVersion();
    log.info('Database opened, schema version $version');
    return database;
  } catch (_) {
    await _closeQuietly(database);
    rethrow;
  }
}

/// 讀回佇列與設定；存的佇列對不起來就另存一份再清掉。資料庫檔壞了就丟出去。
Future<Storage> _restore(
  AppDatabase database,
  File file,
  Log log,
  DateTime Function() now,
) async {
  final settings = await _loadSettings(database, log);
  final recent = await _loadRecent(database, log);
  final playlists = await _loadPlaylists(database, log);
  final store = QueueStore(database);
  try {
    return (
      database: database,
      // 只記錯誤的型別：讀不懂的內容裡有曲名。
      saved: await store.load(
        onUnreadableTemporary: (error) => log.warning(
          'The saved temporary play is unreadable (${error.runtimeType}); '
          'dropped it',
        ),
      ),
      settings: settings,
      recent: recent,
      playlists: playlists,
      notice: null,
    );
  } catch (error, stackTrace) {
    if (isCorruptDatabase(error)) rethrow;
    log.error(
      'Restoring the saved queue failed (${describeDatabaseError(error)})',
      stackTrace: stackTrace,
    );
  }
  final backup = unreadableBackupFile(file, now());
  try {
    await database.copyTo(backup);
    await store.clear();
  } catch (error, stackTrace) {
    if (isCorruptDatabase(error)) rethrow;
    log.error(
      'Keeping a copy of the unreadable queue failed; nothing will be saved '
      'this time (${describeDatabaseError(error)})',
      stackTrace: stackTrace,
    );
    await _closeQuietly(database);
    return _withoutDatabase(const DatabaseUnavailable());
  }
  log.warning(
    'Kept the unreadable queue in ${_describe(backup)}; starting with an empty '
    'queue',
  );
  await _prune(file, backup, log);
  return (
    database: database,
    saved: null,
    settings: settings,
    recent: recent,
    playlists: playlists,
    notice: const QueueUnreadable(),
  );
}

/// 讀不回來時用預設值；資料庫檔壞了就丟出去。
Future<Map<String, String>> _loadSettings(AppDatabase database, Log log) async {
  try {
    return await SettingsStore(database).load();
  } catch (error, stackTrace) {
    if (isCorruptDatabase(error)) rethrow;
    log.error(
      'Restoring the settings failed; using the defaults (${describeDatabaseError(error)})',
      stackTrace: stackTrace,
    );
    return const {};
  }
}

/// 讀不回來時當成還沒聽過；資料庫檔壞了就丟出去。
Future<List<Track>> _loadRecent(AppDatabase database, Log log) async {
  try {
    return await PlayHistoryStore(database).recent(PlayHistory.length);
  } catch (error) {
    if (isCorruptDatabase(error)) rethrow;
    log.error(
      'Restoring the play history failed (${describeDatabaseError(error)})',
    );
    return const [];
  }
}

/// 讀不回來時是 null，畫面出來之後再讀一次；資料庫檔壞了就丟出去。
Future<List<LocalPlaylist>?> _loadPlaylists(
  AppDatabase database,
  Log log,
) async {
  try {
    return await PlaylistStore(database).all();
  } catch (error) {
    if (isCorruptDatabase(error)) rethrow;
    log.error(
      'Restoring the playlists failed (${describeDatabaseError(error)})',
    );
    return null;
  }
}

Future<void> _closeQuietly(AppDatabase database) async {
  try {
    await database.close();
  } catch (_) {
    // 本來就沒開起來，關不了也沒關係。
  }
}

String _describe(File file) => '${_name(file)} (${file.lengthSync()} bytes)';

String _name(File file) => file.uri.pathSegments.last;
