import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android 的三種指令（建置、integration_test、實跑）都要關掉 Rust 的除錯資訊：少
/// 帶一個，cargo 就另編一份十幾 GB 的。把 `tool/` 複製到暫存的 repo（用它自己的
/// 鎖）真的跑，`flutter` 等換成假的，記下收到的環境變數。
void main() {
  late String root;

  setUp(() {
    root = Directory.systemTemp
        .createTempSync('fmp_android_env_')
        .resolveSymbolicLinksSync();
    void run(String executable, List<String> args) {
      final result = Process.runSync(executable, args);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    run('git', ['init', '-q', root]);
    Directory('$root/app').createSync();
    run('cp', ['-R', 'tool', '$root/app/tool']);
    Directory('$root/bin').createSync();
    void fake(String name, String body) {
      File('$root/bin/$name').writeAsStringSync('#!/bin/sh\n$body\n');
      run('chmod', ['+x', '$root/bin/$name']);
    }

    fake(
      'flutter',
      '''
if [ "\$1" = devices ]; then
  echo '[{"id": "emulator-1", "targetPlatform": "android-arm64", "emulator": true}]'
  exit
fi
echo "debug=\$CARGO_PROFILE_DEV_DEBUG incremental=\$CARGO_INCREMENTAL \$*" >> "$root/calls"''',
    );
    fake('adb', ':');
    fake('xcodebuild', ':');
    fake('xcrun', "echo '{\"devices\": {}}'");
    // 完整檢查在 quick 之後的平台步驟，外部指令用它真的 shell。
    File('$root/app/tool/platforms.dart').writeAsStringSync('''
import 'dart:io';
import 'src/full_gate.dart';
import 'src/gate.dart';
import 'src/shared_devices.dart';
import 'src/steps.dart';

Future<void> main() async {
  final app = Directory.current;
  await runSteps(platformSteps(
    app: app,
    shell: gateShell(),
    integrationTests: const ['integration_test/app_test.dart'],
    out: stdout,
    winpcLogs: app,
    locksFor: (devices) => SharedDevices.forRepo(app, devices),
    skipWindows: true,
  ), stdout);
}
''');
  });
  tearDown(() => Directory(root).deleteSync(recursive: true));

  /// 跑 `tool/<script>`，回傳對 Android 下的 `flutter` 指令。
  Future<List<String>> androidCalls(String script, List<String> args) async {
    final result = await Process.run(
      'dart',
      ['tool/$script', ...args],
      workingDirectory: '$root/app',
      environment: {'PATH': '$root/bin:${Platform.environment['PATH']}'},
    );
    final calls = File('$root/calls');
    expect(
      calls.existsSync(),
      isTrue,
      reason: '${result.stdout}${result.stderr}',
    );
    return [
      for (final call in calls.readAsLinesSync())
        if (call.contains(' build apk ') || call.contains(' -d emulator-1'))
          call,
    ];
  }

  test('the full gate builds and tests Android without Rust debug '
      'info', () async {
    expect(await androidCalls('platforms.dart', []), [
      startsWith('debug=0 incremental=0 build apk '),
      startsWith('debug=0 incremental=0 test integration_test/app_test.dart '),
    ]);
  });

  test('so does a real run on Android', () async {
    expect(
      await androidCalls('real_run.dart', [
        '-d',
        'android',
        'integration_test/real_run/search_and_play_run.dart',
      ]),
      [startsWith('debug=0 incremental=0 test integration_test/real_run/')],
    );
  });
}
