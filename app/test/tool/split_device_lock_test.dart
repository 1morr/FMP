import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 三台裝置各一把鎖（票 083），從包裝指令 `tool/device_lock.dart` 看。都在
/// 暫存的 git repo 與它的 worktree 裡跑，不碰開發機上真的鎖。「舊分支」是拆開
/// 之前的包裝指令，原樣存在 `support/old_branch/`。
void main() {
  final tool = File('tool/device_lock.dart').absolute.path;
  final oldTool = File('test/tool/support/old_branch/device_lock.dart')
      .absolute
      .path;
  const limit = Timeout(Duration(minutes: 1));
  late String root;
  late String a;
  late String b;
  final children = <_Child>[];

  setUp(() {
    root = Directory.systemTemp
        .createTempSync('fmp_split_lock_')
        .resolveSymbolicLinksSync();
    a = '$root/a';
    b = '$root/b';
    void git(List<String> args) {
      final result = Process.runSync('git', [
        '-c',
        'user.name=t',
        '-c',
        'user.email=t@example.invalid',
        ...args,
      ], workingDirectory: a);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    Directory(a).createSync();
    git(['init', '-q']);
    git(['commit', '-q', '--allow-empty', '-m', 'init']);
    git(['worktree', 'add', '-q', b]);
    // 假的 adb，不碰開發機上真的 adb server。
    Directory('$root/bin').createSync();
    File('$root/bin/adb')
        .writeAsStringSync('#!/bin/sh\necho "\$*" >> "$root/adb-calls"\n');
    Process.runSync('chmod', ['+x', '$root/bin/adb']);
  });
  tearDown(() async {
    for (final child in children) {
      child.finish();
    }
    await Future.wait([for (final child in children) child.exitCode]);
    children.clear();
    Directory(root).deleteSync(recursive: true);
  });

  Future<_Child> start(String repo, String script, List<String> args) async {
    final child = _Child(
      await Process.start(
        'dart',
        [script, ...args],
        workingDirectory: repo,
        environment: {'PATH': '$root/bin:${Platform.environment['PATH']}'},
      ),
    );
    children.add(child);
    return child;
  }

  /// 拿著鎖直到 [_Child.finish]：指令是等 stdin 關掉的 `cat`。
  Future<_Child> hold(String repo, List<String> flags, {String? script}) async {
    final child = await start(repo, script ?? tool, [
      ...flags,
      '--',
      'sh',
      '-c',
      'echo holding; cat',
    ]);
    await child.waitFor('holding');
    return child;
  }

  Future<_Child> echo(String repo, List<String> flags, {String? script}) =>
      start(repo, script ?? tool, [...flags, '--', 'echo', 'ran']);

  Future<void> runsAtOnce(_Child child) async {
    expect(
      await child.exitCode.timeout(const Duration(seconds: 30)),
      0,
      reason: child.output,
    );
    expect(child.output, contains('ran\n'));
    expect(child.output, isNot(contains('Waiting')));
  }

  Future<void> waitsFor(_Child child, _Child holder) async {
    await child.waitFor('Waiting');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(child.output, isNot(contains('ran\n')));
    holder.finish();
    expect(await child.exitCode, 0, reason: child.output);
    expect(child.output, contains('ran\n'));
  }

  for (final (held, wanted) in [
    ('--android', '--macos'),
    ('--macos', '--ios'),
    ('--ios', '--android'),
  ]) {
    test('one worktree on $held does not block another on $wanted', () async {
      await hold(a, [held]);
      await runsAtOnce(await echo(b, [wanted]));
    }, timeout: limit);
  }

  for (final device in ['--macos', '--ios', '--android']) {
    test('$device in two worktrees: the later one names the holder and since '
        'when, and waits', () async {
      final holder = await hold(a, [device]);
      final later = await echo(b, [device]);
      await later.waitFor('Waiting');

      expect(
        later.output,
        matches(
          RegExp('held by worktree $a, pid \\d+, since \\d{4}-\\d\\d-\\d\\dT'),
        ),
      );
      await waitsFor(later, holder);
    }, timeout: limit);
  }

  test('a holder killed with -9 lets the next worktree in', () async {
    final holder = await hold(a, ['--ios']);
    holder.kill();
    await holder.exitCode;

    await runsAtOnce(await echo(b, ['--ios']));
  }, timeout: limit);

  test('without a device flag the command waits for every device', () async {
    final holder = await hold(a, ['--android']);
    await waitsFor(await echo(b, []), holder);
  }, timeout: limit);

  test('two worktrees naming the same devices in opposite order both '
      'finish', () async {
    for (var i = 0; i < 3; i++) {
      final both = [
        await echo(a, ['--macos', '--android']),
        await echo(b, ['--android', '--macos']),
      ];
      for (final child in both) {
        expect(
          await child.exitCode.timeout(const Duration(seconds: 15)),
          0,
          reason: child.output,
        );
      }
    }
  }, timeout: limit);

  test('only a command for Android starts the adb server', () async {
    await runsAtOnce(await echo(a, ['--macos', '--ios']));
    expect(File('$root/adb-calls').existsSync(), isFalse);
    await runsAtOnce(await echo(a, ['--android']));
    expect(
      File('$root/adb-calls').readAsStringSync(),
      contains('start-server'),
    );
  }, timeout: limit);

  group('within one worktree', () {
    Future<int> held(String repo, List<String> flags) async =>
        (await start(repo, tool, [...flags, '--held'])).exitCode;

    test('a held device runs at once; --held answers per device', () async {
      await hold(a, ['--macos', '--ios']);

      await runsAtOnce(await echo(a, ['--macos']));
      expect(await held(a, ['--ios']), 0);
      expect(await held(a, ['--android']), 1);
      expect(await held(a, []), 1);
      expect(await held(b, ['--ios']), 1);
    }, timeout: limit);

    test('a later device is added to the ones held', () async {
      await hold(a, ['--macos']);
      await runsAtOnce(await echo(a, ['--ios']));
    }, timeout: limit);

    test('an earlier device than the ones held is refused at once: waiting '
        'for it could block both worktrees for good', () async {
      await hold(a, ['--android']);
      for (final flags in [
        ['--macos'],
        <String>[],
      ]) {
        final child = await echo(a, flags);
        expect(
          await child.exitCode.timeout(const Duration(seconds: 15)),
          isNot(0),
        );
        expect(child.output, contains('together'));
        expect(child.output, isNot(contains('ran\n')));
      }
    }, timeout: limit);

    test('winpc comes last: holding it and asking for a Mac device is refused '
        'too', () async {
      await hold(a, ['--winpc']);
      final child = await echo(a, ['--macos']);
      expect(
        await child.exitCode.timeout(const Duration(seconds: 15)),
        isNot(0),
      );
      expect(child.output, contains('--macos --winpc'));
      expect(child.output, isNot(contains('ran\n')));
    }, timeout: limit);

    test('a Mac device held, winpc is added to it', () async {
      await hold(a, ['--macos']);
      await runsAtOnce(await echo(a, ['--winpc']));
    }, timeout: limit);
  });

  group('a branch from before the split', () {
    test('waits while a new one uses any device', () async {
      final holder = await hold(a, ['--android']);
      await waitsFor(await echo(b, [], script: oldTool), holder);
    }, timeout: limit);

    test('waits for both of two new ones on different devices', () async {
      final first = await hold(a, ['--android']);
      final second = await hold(b, ['--ios']);
      Directory('$root/c').createSync();
      final added = Process.runSync('git', [
        'worktree',
        'add',
        '-q',
        '--detach',
        '$root/c',
      ], workingDirectory: a);
      expect(added.exitCode, 0, reason: '${added.stderr}');
      final old = await echo('$root/c', [], script: oldTool);
      await old.waitFor('Waiting');
      first.finish();
      await first.exitCode;
      await waitsFor(old, second);
    }, timeout: limit);

    for (final device in ['--macos', '--ios', '--android']) {
      test('keeps a new one off $device while it runs', () async {
        final holder = await hold(a, [], script: oldTool);
        await waitsFor(await echo(b, [device]), holder);
      }, timeout: limit);
    }

    test('leaves winpc alone, as before', () async {
      await hold(a, [], script: oldTool);
      await runsAtOnce(await echo(b, ['--winpc']));
    }, timeout: limit);

    test('killed earlier, its leftover .holder does not make it believe it '
        'still holds the lock while a new one runs', () async {
      final dead = await hold(a, [], script: oldTool);
      dead.kill();
      await dead.exitCode;
      expect(File('$a/.git/fmp-device.lock.holder').existsSync(), isTrue);

      final holder = await hold(b, ['--android']);
      final old = await start(a, oldTool, ['--held']);
      expect(await old.exitCode, 1);
      await waitsFor(await echo(a, [], script: oldTool), holder);
    }, timeout: limit);
  });
}

/// 子行程，收集它的 stdout 與 stderr。
class _Child {
  _Child(this._process) {
    for (final stream in [_process.stdout, _process.stderr]) {
      stream.transform(utf8.decoder).listen(_onData);
    }
  }

  final Process _process;
  final _output = StringBuffer();
  final _waiters = <(String, Completer<void>)>[];

  String get output => _output.toString();
  Future<int> get exitCode => _process.exitCode;

  void _onData(String data) {
    _output.write(data);
    for (final (text, done) in [..._waiters]) {
      if (output.contains(text)) {
        _waiters.remove((text, done));
        done.complete();
      }
    }
  }

  Future<void> waitFor(String text) {
    if (output.contains(text)) return Future.value();
    final done = Completer<void>();
    _waiters.add((text, done));
    // 先結束了就不必等到期限。
    unawaited(
      exitCode.then((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (!done.isCompleted) {
          done.completeError(StateError('no "$text" in:\n$output'));
        }
      }),
    );
    return done.future.timeout(const Duration(seconds: 30));
  }

  /// 關掉 stdin：[main] 的 `hold` 就結束並放鎖。
  void finish() => unawaited(_process.stdin.close().catchError((_) {}));

  void kill() => _process.kill(ProcessSignal.sigkill);
}
