import 'dart:async';
import 'dart:io';

import 'device_lock.dart';

/// 擋住拆鎖之前的舊分支（票 083）。它們只認得 `fmp-device.lock`，而且要獨占；
/// 用 Mac 裝置的新程式在同一個檔上拿共享鎖：新的彼此不擋，和舊的互擋。
///
/// **何時拿掉**：每個還在用的分支都含票 083 的合併之後（`git worktree list`
/// 逐一 `git merge-base --is-ancestor <那次合併> <分支>`）。拿掉時刪這個檔、
/// `test/tool/support/old_branch/`、`split_device_lock_test.dart` 的
/// 「a branch from before the split」一組，以及 `shared_devices.dart` 用到
/// [OldBranchLock] 的地方。
class OldBranchLock {
  OldBranchLock(
    Directory lockDir, {
    required String worktree,
    this.patience = const Duration(minutes: 1),
  }) : _lock = DeviceLock(
         File('${lockDir.path}/$fileName'),
         worktree: worktree,
       );

  static const fileName = 'fmp-device.lock';

  /// 等超過這麼久，就說明是在等舊分支。
  final Duration patience;

  /// 只借它的檔案與持有者資訊；它自己的上鎖是獨占的，這裡不用。
  final DeviceLock _lock;
  RandomAccessFile? _handle;

  /// 舊分支正占著。會打開再關掉鎖檔，所以持有共享鎖的行程不能呼叫（fcntl 會
  /// 放掉鎖）。
  Future<bool> get blocked async {
    if (_handle != null) throw StateError('blocked would release the lock');
    final probe = await _lock.file.open(mode: FileMode.append);
    try {
      return !await DeviceLock.tryLock(probe, FileLock.shared);
    } finally {
      await probe.close();
    }
  }

  /// 等舊分支放掉再拿共享鎖。
  ///
  /// 拿到後改寫 `.holder`：舊程式看它判斷鎖是不是自己的，被 `kill -9` 的舊程式
  /// 留下的內容會讓它誤認。
  Future<void> acquire(StringSink out) async {
    if (_handle != null) return;
    final handle = await _lock.file.open(mode: FileMode.append);
    try {
      if (!await DeviceLock.tryLock(handle, FileLock.shared)) {
        out.writeln(
          'Waiting for the shared-device lock ${_lock.file.path}, '
          'held by ${_lock.describeHolder()}',
        );
        final reminder = Timer(
          patience,
          () => out.writeln(
            'Still waiting: a branch from before the lock was split (ticket '
            '083) is using the devices, ${_lock.describeHolder()}. Merging '
            'main into it lets both run at the same time.',
          ),
        );
        try {
          await handle.lock(FileLock.blockingShared);
        } finally {
          reminder.cancel();
        }
      }
      _lock.writeHolder();
    } on Object {
      await handle.close();
      rethrow;
    }
    _handle = handle;
  }

  Future<void> release() async {
    final handle = _handle;
    if (handle == null) return;
    _handle = null;
    try {
      // 別的新程式可能在這之後寫過，只刪自己的；讀完之後也可能被別人改寫又刪掉。
      if (_lock.readHolder()?.pid == pid) {
        try {
          _lock.holderFile.deleteSync();
        } on PathNotFoundException {
          // 已經不在了。
        }
      }
      await handle.unlock();
    } finally {
      await handle.close();
    }
  }
}
