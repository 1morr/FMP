import 'dart:convert';
import 'dart:io';

/// 完整閘門、實跑與包裝指令開的每個指令都帶的環境變數。
///
/// - `ADB_MDNS`：讓它們順手叫起來的 adb server 不開 mDNS。platform-tools 37.0.1 的
///   adb server 會被區網的 mDNS 封包弄當（brief 事實 K15）。只在 server 啟動時有
///   作用，不影響已經在跑的 server。
/// - `CARGO_*`：Android 的 debug 版不留 Rust（fjs）的除錯資訊與增量編譯的檔，
///   `build/fjs` 從約 13 GB 降到 5 GB。Android 的建置、integration_test、實跑都要
///   帶一樣的，不然 cargo 另編一份、兩份並存。代價是 Rust 閃退的堆疊沒有行號。
const sharedDeviceEnvironment = {
  'ADB_MDNS': '0',
  'CARGO_PROFILE_DEV_DEBUG': '0',
  'CARGO_INCREMENTAL': '0',
};

/// 讓 adb server 以 `ADB_MDNS=0` 跑起來（brief 事實 K15）：server 不在時
/// 啟動它，在跑時什麼都不做，不會打斷別的 session。Orca 等閘門外的工具叫起來
/// 的 server 不帶這個變數，所以拿到共用裝置鎖就先叫一次。沒裝 adb 時略過。
Future<void> startAdbServer() async {
  try {
    await Process.run('adb', [
      'start-server',
    ], environment: sharedDeviceEnvironment);
  } on ProcessException {
    // 這台機器沒有 adb：用不到 Android 模擬器。
  }
}

/// 所有 worktree 共用的裝置，各一把鎖。宣告的順序就是拿鎖的順序：要好幾把時
/// 每個人都照它拿，才不會互等（`shared_devices.dart`）。
enum SharedDevice {
  /// macOS 上的 `com.personal.fmp.dev`。
  macos('fmp-macos.lock'),
  ios('fmp-ios.lock'),
  android('fmp-android.lock'),

  /// `winpc` 的 `C:\fmp-wt` 與桌面。
  winpc('fmp-winpc.lock');

  const SharedDevice(this.fileName);

  final String fileName;

  /// Mac 上的三種。包裝指令沒指定裝置、`tool/perf.dart` 要獨占時拿這些。
  static const mac = {macos, ios, android};
}

/// [dir] 所在 repo 放鎖的地方，git common dir（所有 worktree 共用的 `.git`），和
/// [dir] 所在的 worktree。
({Directory lockDir, String worktree}) repoLocks(Directory dir) {
  String git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: dir.path);
    if (result.exitCode != 0) {
      throw ProcessException('git', args, '${result.stderr}', result.exitCode);
    }
    return (result.stdout as String).trim();
  }

  return (
    lockDir: Directory(
      git(['rev-parse', '--path-format=absolute', '--git-common-dir']),
    ),
    worktree: git(['rev-parse', '--show-toplevel']),
  );
}

/// 一把鎖。平常經 `SharedDevices`（`shared_devices.dart`）用，它管順序與舊分支。
///
/// 鎖是 [file] 上的 OS 檔案鎖（Dart 的 [RandomAccessFile.lock]，POSIX 是
/// fcntl）。持有的行程結束（含 `kill -9`、當掉）時 OS 會放掉它，不會留下
/// 永久的鎖。持有者是誰另外寫在 [holderFile]，等待的一方印出來。
///
/// fcntl 鎖屬於整個行程：同一個行程裡另外打開 [file] 再關掉，鎖就會被放掉。
/// 所以 [file] 除了持鎖的 handle 之外不碰，持有者資訊放另一個檔。
class DeviceLock {
  DeviceLock(this.file, {required this.worktree});

  factory DeviceLock.forRepo(Directory dir, SharedDevice device) {
    final (:lockDir, :worktree) = repoLocks(dir);
    return DeviceLock(
      File('${lockDir.path}/${device.fileName}'),
      worktree: worktree,
    );
  }

  /// 非阻塞上鎖時「別人持有」的 errno：macOS 的 EAGAIN（35）；Linux 的
  /// EAGAIN（11）與 EACCES（13）。其他錯誤照常拋出。
  static const _heldElsewhere = {35, 11, 13};

  final File file;

  /// 持有者所在的 worktree，寫進持有者資訊。
  final String worktree;

  File get holderFile => File('${file.path}.holder');

  RandomAccessFile? _handle;

  bool get isHeld => _handle != null;

  /// 鎖是否被這個 worktree 的行程持有：持有者資訊的 worktree 是 [worktree]，
  /// 而且鎖確實被佔著（持有者被 `kill -9` 時資訊檔會留著）。
  ///
  /// 會打開再關掉 [file]，所以不能在持有這把鎖的行程裡呼叫（fcntl 會放掉鎖）。
  Future<bool> heldByThisWorktree() async {
    if (isHeld) throw StateError('heldByThisWorktree() would release the lock');
    if (readHolder()?.worktree != worktree) return false;
    final probe = await file.open(mode: FileMode.append);
    try {
      if (!await tryLock(probe)) return true;
      await probe.unlock();
      return false;
    } finally {
      await probe.close();
    }
  }

  /// 取得鎖；別人持有時先在 [out] 印出持有者，再等到它放掉。失敗時丟例外，鎖
  /// 已經放掉。
  Future<void> acquire(StringSink out) async {
    if (_handle != null) return;
    final handle = await file.open(mode: FileMode.append);
    try {
      if (!await tryLock(handle)) {
        out.writeln(
          'Waiting for the shared-device lock ${file.path}, '
          'held by ${describeHolder()}',
        );
        await handle.lock(FileLock.blockingExclusive);
      }
      writeHolder();
      out.writeln('Holding the shared-device lock ${file.path}');
    } on Object {
      // 關掉就放鎖（fcntl）。沒寫完的 `.holder` 留著無妨：鎖沒人占就不算持有。
      await handle.close();
      rethrow;
    }
    _handle = handle;
  }

  /// 放鎖。刪不掉 `.holder` 時照樣放，再把錯誤丟出來。
  Future<void> release() async {
    final handle = _handle;
    if (handle == null) return;
    _handle = null;
    try {
      if (holderFile.existsSync()) holderFile.deleteSync();
      await handle.unlock();
    } finally {
      await handle.close();
    }
  }

  /// 不等待地上鎖：拿到回 true，別人持有回 false，其他錯誤照常拋出。
  static Future<bool> tryLock(
    RandomAccessFile handle, [
    FileLock mode = FileLock.exclusive,
  ]) async {
    try {
      await handle.lock(mode);
      return true;
    } on FileSystemException catch (error) {
      if (_heldElsewhere.contains(error.osError?.errorCode)) return false;
      rethrow;
    }
  }

  void writeHolder() => holderFile.writeAsStringSync(
    jsonEncode({
      'worktree': worktree,
      'pid': pid,
      'started': DateTime.now().toIso8601String(),
    }),
  );

  String describeHolder() {
    final holder = readHolder();
    if (holder == null) {
      return 'an unknown process (no readable ${holderFile.path})';
    }
    final (:worktree, :pid, :started) = holder;
    return 'worktree $worktree, pid $pid, since $started';
  }

  /// 讀不到時回 null：持有者剛拿到鎖、還沒寫完資訊，或資訊檔被手動刪了。
  ({String worktree, int pid, String started})? readHolder() {
    try {
      final {
        'worktree': String worktree,
        'pid': int pid,
        'started': String started,
      } = jsonDecode(holderFile.readAsStringSync()) as Map<String, dynamic>;
      return (worktree: worktree, pid: pid, started: started);
    } on Object {
      return null;
    }
  }
}
