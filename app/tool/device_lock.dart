import 'dart:async';
import 'dart:io';

import 'src/device_lock.dart';
import 'src/shared_devices.dart';

/// 拿共用裝置鎖再執行一個指令（docs/development.md〈平台〉〈開發環境與閘門〉）。照 util-linux `flock(1)`
/// 「包住一個指令」的慣例：
///
///     dart run tool/device_lock.dart [--repo <目錄>] [裝置...] -- <指令> [參數...]
///     dart run tool/device_lock.dart [--repo <目錄>] [裝置...] --held
///
/// 裝置是 `--macos`、`--ios`、`--android`、`--winpc`，可以給好幾個，順序不拘；都
/// 不給是 Mac 上的三種。只要用得到的就好，別的 worktree 才能同時用其他的。
///
/// - 第一種：拿 <目錄>（預設是目前目錄）所在 repo 的鎖，執行指令，指令結束
///   就放掉鎖，退出碼是指令的退出碼（被訊號結束時是 128 + 訊號編號）。別的
///   worktree 持有時印出持有者並等待；同一個 worktree 已持有（完整閘門、
///   外層或背景的包裝指令）時直接執行，不會等自己；只持有後面的、還缺前面的
///   時報錯（[SharedDevices.acquireMissing]）。收到 SIGINT、SIGTERM、
///   SIGHUP 時轉給指令，等它結束才放鎖。拿到鎖後先跑一次
///   `adb start-server`（server 在跑時什麼都不做；沒要 Android 時不跑），
///   指令與它都帶 [sharedDeviceEnvironment]（`ADB_MDNS=0`）。
/// - 第二種（`--held`）：這個 worktree 持有這些鎖時退出碼 0，否則 1。給
///   `tool/winpc/lock_guard.sh` 用。
///
/// 訊息都印到 stderr，指令的輸出原樣留在 stdout。
Future<void> main(List<String> args) async {
  var rest = args;
  var repo = Directory.current;
  if (rest.length >= 2 && rest.first == '--repo') {
    repo = Directory(rest[1]);
    rest = rest.sublist(2);
  }
  final named = <SharedDevice>{};
  while (rest.isNotEmpty) {
    final device = SharedDevice.values
        .where((d) => '--${d.name}' == rest.first)
        .firstOrNull;
    if (device == null) break;
    named.add(device);
    rest = rest.sublist(1);
  }
  final devices = SharedDevices.forRepo(
    repo,
    named.isEmpty ? SharedDevice.mac : named,
  );

  if (rest.length == 1 && rest.single == '--held') {
    exit(await devices.heldByThisWorktree() ? 0 : 1);
  }
  if (rest.length < 2 || rest.first != '--') {
    const usage = 'dart run tool/device_lock.dart [--repo <dir>] [device...]';
    stderr.writeln(
      'usage: $usage -- <command> [args...]\n'
      '       $usage --held\n'
      'devices: --macos --ios --android --winpc (default: the first three)',
    );
    exit(64);
  }

  final [executable, ...arguments] = rest.sublist(1);
  try {
    await devices.acquireMissing(stderr);
  } on StateError catch (error) {
    stderr.writeln(error.message);
    exit(1);
  }
  if (devices.holds(SharedDevice.android)) await startAdbServer();

  final process = await Process.start(
    executable,
    arguments,
    mode: ProcessStartMode.inheritStdio,
    environment: sharedDeviceEnvironment,
  );
  final forwarded = [
    for (final signal in [
      ProcessSignal.sigint,
      ProcessSignal.sigterm,
      ProcessSignal.sighup,
    ])
      signal.watch().listen(process.kill),
  ];
  final code = await process.exitCode;
  for (final subscription in forwarded) {
    await subscription.cancel();
  }
  await devices.release();
  // 被訊號結束時 Dart 給負的訊號編號；照 shell 的慣例換成 128 + n。
  exit(code < 0 ? 128 - code : code);
}
