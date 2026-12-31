import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/database_backup.dart';
import 'package:fmp/data/database_lock.dart';
import 'package:fmp/platform/database_file.dart';

/// 有改動的日子備份資料庫一次（決定 0167）。
class DatabaseUpkeep {
  DatabaseUpkeep(
    this._file,
    this._database,
    this._log, {
    this.now = DateTime.now,
  }) : _backups = DatabaseBackups(
         databaseBackupDirectory(_file),
         warn: _log.warning,
       );

  final File _file;
  final AppDatabase _database;
  final Log _log;
  final DateTime Function() now;
  final DatabaseBackups _backups;
  Future<void>? _running;

  /// 今天還沒備份、而且上次備份之後改過，就備份。做不成只記 log，下次再試。
  Future<void> backUpIfDue() =>
      _running ??= _backUpIfDue().whenComplete(() => _running = null);

  bool _due(DateTime at) {
    final last = _backups.list().firstOrNull;
    if (last == null) return true;
    if (_backups.hasOneOn(at)) return false;
    // 備份的時間比現在晚是時鐘調過，看不出改過沒有。
    return last.takenAt.isAfter(at) ||
        _file.lastModifiedSync().isAfter(last.takenAt);
  }

  Future<void> _backUpIfDue() async {
    try {
      if (!_due(now())) return;
      await DatabaseLock.hold(_file, () async {
        // 等鎖的時候，另一個 App 可能已經備份好了。
        final at = now();
        if (!_due(at)) return;
        // 經過 App 開著的那條連線：另開一條的話，複製時別人寫不進去。
        final made = await _backups.take(_database.copyTo, at);
        _log.info(
          'Backed up the database to ${made.name} '
          '(${made.file.lengthSync()} bytes)',
        );
      });
    } on Object catch (error) {
      _log.error(
        'Backing up the database failed (${describeDatabaseError(error)})',
      );
    }
  }
}

/// `main` 開好資料庫後 override 進來；沒有資料庫時是 null，不備份。
final databaseUpkeepProvider = Provider<DatabaseUpkeep?>((ref) => null);

/// 第一個畫面出來之後看要不要備份，之後每次切回 App 再看一次：App 會連開好幾天。
final databaseUpkeepScheduleProvider = Provider<void>((ref) {
  final upkeep = ref.watch(databaseUpkeepProvider);
  if (upkeep == null) return;
  void look() => unawaited(upkeep.backUpIfDue());
  WidgetsBinding.instance.addPostFrameCallback((_) => look());
  final app = AppLifecycleListener(onResume: look);
  ref.onDispose(app.dispose);
});
