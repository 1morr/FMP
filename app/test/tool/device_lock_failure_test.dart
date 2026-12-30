import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/device_lock.dart';
import '../../tool/src/full_gate.dart';
import '../../tool/src/old_branch_lock.dart';
import '../../tool/src/shared_devices.dart';
import '../../tool/src/steps.dart';

/// 拿鎖到放鎖之間任何一處失敗（磁碟滿、沒有權限、輸出斷掉），都不能留下鎖，也不能
/// 沒拿齊就用裝置。鎖有沒有放由另一個行程試：同一個行程看不出來。
void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('fmp_lock_fail_'));
  tearDown(() {
    Process.runSync('chmod', ['u+w', dir.path]);
    dir.deleteSync(recursive: true);
  });

  /// 還鎖著的檔名。
  List<String> locked() {
    final result = Process.runSync('python3', [
      '-I',
      '-c',
      '''
import fcntl, glob, os, sys
for path in sorted(glob.glob(sys.argv[1] + "/*.lock")):
    with open(path, "r+") as f:
        try:
            fcntl.lockf(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            print(os.path.basename(path))
''',
      dir.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).split('\n')..removeLast();
  }

  SharedDevices all() => SharedDevices(
    dir,
    worktree: '/work/this-ticket',
    devices: SharedDevice.values.toSet(),
  );

  void expectNothingHeld(SharedDevices devices) {
    expect(locked(), isEmpty);
    expect(SharedDevice.values.where(devices.holds), isEmpty);
  }

  final files = [
    for (final device in SharedDevice.values) device.fileName,
    OldBranchLock.fileName,
  ];

  test('the check itself sees a held lock', () async {
    final devices = all();
    await devices.acquire(StringBuffer());
    expect(locked(), unorderedEquals(files));
    await devices.release();
    expectNothingHeld(devices);
  });

  for (final file in files) {
    test('writing the holder of $file fails: acquire fails and leaves nothing '
        'locked', () async {
      // 同名的目錄讓寫入失敗。
      Directory('${dir.path}/$file.holder').createSync();
      final devices = all();

      await expectLater(
        devices.acquire(StringBuffer()),
        throwsA(isA<FileSystemException>()),
      );
      expectNothingHeld(devices);
    });

    test('opening $file fails: acquire fails and leaves nothing '
        'locked', () async {
      Directory('${dir.path}/$file').createSync();
      final devices = all();

      await expectLater(
        devices.acquire(StringBuffer()),
        throwsA(isA<FileSystemException>()),
      );
      Directory('${dir.path}/$file').deleteSync();
      expectNothingHeld(devices);
    });
  }

  for (var line = 1; line <= SharedDevice.values.length; line++) {
    test('printing line $line fails: acquire fails and leaves nothing '
        'locked', () async {
      final devices = all();
      await expectLater(
        devices.acquire(_BrokenSink(line)),
        throwsA(isA<StateError>()),
      );
      expectNothingHeld(devices);
    });
  }

  test('removing the holders fails: release says so and still unlocks every '
      'device', () async {
    final devices = all();
    await devices.acquire(StringBuffer());
    Process.runSync('chmod', ['u-w', dir.path]);

    await expectLater(devices.release(), throwsA(isA<FileSystemException>()));
    expectNothingHeld(devices);
  });

  for (final broken in [SharedDevice.macos.fileName, OldBranchLock.fileName]) {
    test('the gate with a broken $broken: nothing runs on the device it could '
        'not lock, and no lock outlives its section', () async {
      Directory('${dir.path}/$broken.holder').createSync();
      final out = StringBuffer();
      final during = <String, List<String>>{};
      final steps = platformSteps(
        app: Directory('/repo/app'),
        shell: _RecordingShell((command) => during[command] = locked()),
        integrationTests: const ['integration_test/app_test.dart'],
        out: out,
        winpcLogs: dir,
        locksFor: (devices) =>
            SharedDevices(dir, worktree: '/repo', devices: devices),
        skipWindows: true,
      );

      expect(await runSteps(steps, out), isNot(0));

      expect('$out', contains('FAIL lock macos'));
      expect('$out', contains('FAIL native tests macos'));
      expect(during.keys.where((c) => c.contains('-d macos')), isEmpty);
      expect(
        during.keys.where((c) => c.startsWith('xcodebuild test-without')),
        isEmpty,
      );
      expect(
        during.values.expand((l) => l),
        isNot(contains(SharedDevice.macos.fileName)),
      );
      expect(locked(), isEmpty);
    });
  }
}

/// 印到第 [failAt] 行就丟例外。
class _BrokenSink extends StringBuffer {
  _BrokenSink(this.failAt);

  final int failAt;
  var _lines = 0;

  @override
  void writeln([Object? obj = '']) {
    if (++_lines == failAt) throw StateError('broken output');
    super.writeln(obj);
  }
}

class _RecordingShell implements Shell {
  _RecordingShell(this.onRun);

  final void Function(String command) onRun;

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    required Directory workingDirectory,
  }) async {
    onRun([executable, ...arguments].join(' '));
    return 0;
  }

  @override
  Future<String> capture(
    String executable,
    List<String> arguments, {
    required Directory workingDirectory,
  }) async => executable == 'xcrun'
      ? '{"devices": {"iOS": [{"udid": "SIM", "name": "iPhone", '
            '"state": "Booted", "isAvailable": true, "deviceTypeIdentifier": '
            '"com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"}]}}'
      : '[{"id": "emu", "targetPlatform": "android-arm64", "emulator": true}]';
}
