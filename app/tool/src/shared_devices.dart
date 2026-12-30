import 'dart:io';

import 'device_lock.dart';
import 'old_branch_lock.dart';

/// 一次要用的幾台共用裝置（docs/development.md〈開發環境與閘門〉）。每台一把
/// 鎖，不同裝置互不阻擋，同一台同一時間只給一個 worktree 用。
///
/// 鎖是跨 worktree 的：同一個 worktree（同一張票）裡的行程看得到鎖已在自己這邊，
/// 不再自己拿，例如完整閘門呼叫的 `sync.sh`、包裝指令裡再包一次。
///
/// 順序固定是 [SharedDevice] 宣告的順序，最後一台 Mac 裝置之後、`winpc` 之前拿
/// [OldBranchLock]；放的時候反過來。舊分支的順序是它再 `winpc`，和這個相容。
class SharedDevices {
  SharedDevices(
    Directory lockDir, {
    required String worktree,
    required this.devices,
  }) : _locks = {
         for (final device in SharedDevice.values)
           device: DeviceLock(
             File('${lockDir.path}/${device.fileName}'),
             worktree: worktree,
           ),
       },
       _oldBranch = OldBranchLock(lockDir, worktree: worktree);

  /// [dir] 所在 repo 的鎖。
  factory SharedDevices.forRepo(Directory dir, Set<SharedDevice> devices) {
    final (:lockDir, :worktree) = repoLocks(dir);
    return SharedDevices(lockDir, worktree: worktree, devices: devices);
  }

  final Set<SharedDevice> devices;
  final Map<SharedDevice, DeviceLock> _locks;
  final OldBranchLock _oldBranch;

  /// 這個行程拿到、還沒放的，照拿的順序。
  final _taken = <DeviceLock>[];

  /// 這個行程正持有 [device]。
  bool holds(SharedDevice device) => _locks[device]!.isHeld;

  bool get _wantsMac => devices.any(SharedDevice.mac.contains);

  /// [devices] 每一台都已在這個 worktree 手上。
  Future<bool> heldByThisWorktree() async => (await _missing()).missing.isEmpty;

  /// [devices] 裡這個 worktree 還沒拿的，和它已經拿著的 Mac 裝置。
  ///
  /// 舊分支占著時一台都不算拿著：這個 worktree 的另一個行程拿了裝置鎖，卻還在等
  /// 舊分支，裝置還不能用。
  Future<({Set<SharedDevice> missing, Set<SharedDevice> held})>
  _missing() async {
    final held = <SharedDevice>{
      for (final device in {...devices, if (_wantsMac) ...SharedDevice.mac})
        if (await _locks[device]!.heldByThisWorktree()) device,
    };
    if (held.any(SharedDevice.mac.contains) && await _oldBranch.blocked) {
      held.removeAll(SharedDevice.mac);
    }
    return (missing: devices.difference(held), held: held);
  }

  /// 拿 [devices] 裡這個 worktree 還沒拿的；都有了就什麼都不做。別的 worktree
  /// 持有時在 [out] 印出持有者並等待。
  ///
  /// 這個 worktree 已拿著後面的、還缺前面的 Mac 裝置時丟 [StateError]：等下去
  /// 可能和另一個 worktree 互等。
  Future<void> acquireMissing(StringSink out) async {
    final (:missing, :held) = await _missing();
    final heldMac = held.intersection(SharedDevice.mac);
    for (final device in missing.intersection(SharedDevice.mac)) {
      if (heldMac.any((h) => h.index > device.index)) {
        throw StateError(
          'This worktree already holds ${_names(heldMac)} and now asks for '
          '${device.name}, which has to be taken first. Take them together in '
          'the outer command: ${_names({...heldMac, ...devices})}.',
        );
      }
    }
    await _take(missing, out);
  }

  /// 拿全部 [devices]，不看這個 worktree 是不是已經有了：完整閘門用。
  Future<void> acquire(StringSink out) => _take(devices, out);

  Future<void> _take(Set<SharedDevice> wanted, StringSink out) async {
    final mac = wanted.intersection(SharedDevice.mac);
    try {
      for (final device in SharedDevice.values) {
        if (device == SharedDevice.winpc && mac.isNotEmpty) {
          await _oldBranch.acquire(out);
        }
        if (!wanted.contains(device)) continue;
        final lock = _locks[device]!;
        await lock.acquire(out);
        _taken.add(lock);
      }
    } on Object {
      await release();
      rethrow;
    }
  }

  Future<void> release() async {
    await _locks[SharedDevice.winpc]!.release();
    // 先放共享鎖，等著的舊分支才輪得到，不會被下一個要同一台裝置的搶先。
    await _oldBranch.release();
    for (final lock in _taken.reversed) {
      await lock.release();
    }
    _taken.clear();
  }

  static String _names(Set<SharedDevice> devices) => [
    for (final device in SharedDevice.values)
      if (devices.contains(device)) '--${device.name}',
  ].join(' ');
}
