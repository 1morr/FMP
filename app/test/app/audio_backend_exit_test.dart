import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/audio_backend_lifecycle.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/playback/volume.dart';

import '../support/fake_audio_backend.dart';

/// 寫入照 [write] 的存放處。
class _Store implements QueueStore {
  _Store(this.onWrite);

  final Future<void> Function() onWrite;
  final written = <SavedQueue>[];

  @override
  Future<void> write(SavedQueue next, {SavedQueue? stored}) async {
    await onWrite();
    written.add(next);
  }

  @override
  Future<SavedQueue?> load({
    void Function(Object error)? onUnreadableTemporary,
  }) async => null;

  @override
  Future<void> clear() async {}
}

class _HistoryStore implements PlayHistoryStore {
  _HistoryStore(this.onRecord);

  final Future<void> Function() onRecord;

  @override
  Future<void> record(Track track, DateTime at) => onRecord();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// 寫一次要 [delay] 的設定存放處。
class _Settings implements SettingsStore {
  _Settings(this.delay);

  final Duration delay;
  final written = <String>[];

  @override
  Future<Map<String, String>> load() async => const {};

  @override
  Future<void> write(String key, String value) async {
    await Future<void>.delayed(delay);
    written.add(value);
  }
}

/// 釋放時丟錯的後端。
class _BrokenBackend extends FakeAudioBackend {
  @override
  Future<void> dispose() async =>
      throw StateError('https://cdn.example.com/secret-title.m4a');
}

/// 只收 warning 的 log。
class _Warnings implements Log {
  final lines = <String>[];

  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) =>
      lines.add('$message ${error ?? ''} ${stackTrace ?? ''}');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// App 要結束時（例如 Windows 關視窗）先釋放音訊後端：media_kit 的 libmpv
/// 執行緒在 Dart VM 關掉後還呼叫 FFI callback，整個行程會崩潰（brief 事實
/// W11）。接著等排著的存檔寫完，最多等 [exitSaveLimit]。
void main() {
  late Directory dir;
  late Log log;
  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('fmp_exit_');
    log = await Log.open(dir, minimumLevel: LogLevel.error);
  });
  // 不關 log：testWidgets 的假時鐘裡排的寫入做不完，close 會一直等。
  tearDownAll(() => dir.deleteSync(recursive: true));

  /// 照引擎的做法送 `System.requestAppExit`，回傳框架的回答。
  Future<String?> requestAppExit(WidgetTester tester) async {
    const codec = JSONMethodCodec();
    ByteData? reply;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.platform.name,
      codec.encodeMethodCall(
        const MethodCall('System.requestAppExit', {'type': 'cancelable'}),
      ),
      (data) => reply = data,
    );
    final result = codec.decodeEnvelope(reply!) as Map<String, Object?>;
    return result['response'] as String?;
  }

  Widget app(
    FakeAudioBackend Function() create, {
    QueueStore? store,
    PlayHistoryStore? history,
    Log? logs,
  }) => ProviderScope(
    overrides: [
      audioBackendOverride(create),
      if (history != null) playHistoryStoreProvider.overrideWithValue(history),
      if (store != null) ...[
        queueStoreProvider.overrideWithValue(store),
        logProvider.overrideWithValue(logs ?? log),
      ],
    ],
    child: const ExitGuard(child: SizedBox()),
  );

  /// 改了循環、馬上要求結束；回傳框架的回答（還沒答是 null）。
  Future<String? Function()> exitRightAfterRepeat(
    WidgetTester tester,
    QueueStore store, {
    FakeAudioBackend? backend,
    Log? logs,
  }) async {
    await tester.pumpWidget(
      app(() => backend ?? FakeAudioBackend(), store: store, logs: logs),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SizedBox)),
    );
    if (backend != null) container.read(audioBackendProvider);
    container
        .read(queueSaverProvider)!
        .changed(Queue.empty.withRepeat(Repeat.all), null, Duration.zero);
    String? answer;
    unawaited(requestAppExit(tester).then((value) => answer = value));
    await tester.pump();
    return () => answer;
  }

  testWidgets('a change made just before quitting is written before the app '
      'exits, also without a backend', (tester) async {
    final store = _Store(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    final answer = await exitRightAfterRepeat(tester, store);

    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
    expect(answer(), 'exit');
    expect(store.written.single.queue.repeat, Repeat.all);
  });

  testWidgets('the volume is written too, the last value, within the same '
      'limit', (tester) async {
    for (final (delay, saved) in [
      (const Duration(milliseconds: 300), true),
      (const Duration(minutes: 1), false),
    ]) {
      final settings = _Settings(delay);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            logProvider.overrideWithValue(_Warnings()),
            queueStoreProvider.overrideWithValue(
              _Store(() => Future<void>.delayed(delay)),
            ),
            settingsStoreProvider.overrideWithValue(settings),
          ],
          child: const ExitGuard(child: SizedBox()),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SizedBox)),
      );
      container
          .read(queueSaverProvider)!
          .changed(Queue.empty.withRepeat(Repeat.all), null, Duration.zero);
      final volume = container.read(volumeProvider.notifier);
      for (var i = 90; i >= 60; i--) {
        unawaited(volume.setLevel(i / 100));
      }
      String? answer;
      unawaited(requestAppExit(tester).then((value) => answer = value));
      await tester.pump(const Duration(milliseconds: 400));
      expect(answer, isNull);
      await tester.pump(const Duration(milliseconds: 300));
      if (saved) {
        expect(answer, 'exit');
        expect(settings.written.last, '0.6');
      } else {
        expect(answer, isNull);
        // 兩個一起等，不是一個接一個各等 2 秒。
        await tester.pump(exitSaveLimit - const Duration(milliseconds: 700));
        expect(answer, 'exit');
        await tester.pump(const Duration(minutes: 3));
      }
    }
  });

  testWidgets('a save that keeps failing does not keep the app open', (
    tester,
  ) async {
    final answer = await exitRightAfterRepeat(
      tester,
      _Store(() async => throw StateError('disk full')),
    );

    await tester.pump(const Duration(milliseconds: 100));
    expect(answer(), 'exit');
  });

  testWidgets('a save slower than the limit does not keep the app open, and '
      'the backend is already disposed while waiting', (tester) async {
    final backend = FakeAudioBackend();
    final answer = await exitRightAfterRepeat(
      tester,
      _Store(() => Completer<void>().future),
      backend: backend,
    );

    await tester.pump(const Duration(seconds: 1));
    expect(backend.disposed, isTrue);
    expect(answer(), isNull);
    await tester.pump(exitSaveLimit);
    expect(answer(), 'exit');
  });

  testWidgets('a backend that fails to dispose still lets the save finish, '
      'and only the error type is logged', (tester) async {
    final logs = _Warnings();
    final store = _Store(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    final answer = await exitRightAfterRepeat(
      tester,
      store,
      backend: _BrokenBackend(),
      logs: logs,
    );

    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
    expect(answer(), 'exit');
    expect(store.written, hasLength(1));
    expect(logs.lines.single, contains('StateError'));
    expect(logs.lines.single, isNot(contains('secret')));
  });

  /// 佇列與播放紀錄的寫入都還沒好時要求結束。
  Future<String? Function()> exitWhileSaving(
    WidgetTester tester, {
    required Future<void> Function() queue,
    required Future<void> Function() history,
  }) async {
    await tester.pumpWidget(
      app(
        FakeAudioBackend.new,
        store: _Store(queue),
        history: _HistoryStore(history),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SizedBox)),
    );
    container
        .read(queueSaverProvider)!
        .changed(Queue.empty.withRepeat(Repeat.all), null, Duration.zero);
    container
        .read(playHistoryProvider.notifier)
        .record(
          const Track(
            ref: TrackRef(pluginId: 'p', trackId: 't'),
            title: 'T',
            author: 'A',
          ),
        );
    String? answer;
    unawaited(requestAppExit(tester).then((value) => answer = value));
    await tester.pump();
    return () => answer;
  }

  testWidgets('a play just heard is written before the app exits', (
    tester,
  ) async {
    final answer = await exitWhileSaving(
      tester,
      queue: () async {},
      history: () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(answer(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
    expect(answer(), 'exit');
  });

  testWidgets('the queue and the history share one limit', (tester) async {
    final answer = await exitWhileSaving(
      tester,
      queue: () => Completer<void>().future,
      history: () => Completer<void>().future,
    );
    await tester.pump(exitSaveLimit - const Duration(milliseconds: 100));
    expect(answer(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
    expect(answer(), 'exit');
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    FakeAudioBackend backend,
  ) async {
    await tester.pumpWidget(app(() => backend));
    return ProviderScope.containerOf(tester.element(find.byType(SizedBox)));
  }

  testWidgets('the backend is disposed before the app exits', (tester) async {
    final backend = FakeAudioBackend();
    final container = await pump(tester, backend);
    container.read(audioBackendProvider);

    expect(await requestAppExit(tester), 'exit');
    expect(backend.disposed, isTrue);
  });

  testWidgets('without a backend nothing is created on exit', (tester) async {
    var created = 0;
    await tester.pumpWidget(
      app(() {
        created++;
        return FakeAudioBackend();
      }),
    );

    expect(await requestAppExit(tester), 'exit');
    expect(created, 0);
  });

  testWidgets('the provider disposes the backend once, also after an exit '
      'request', (tester) async {
    final backend = FakeAudioBackend();
    final container = await pump(tester, backend);
    container.read(audioBackendProvider);

    await requestAppExit(tester);
    await tester.pumpWidget(const SizedBox());

    expect(backend.calls.where((c) => c == 'dispose'), hasLength(1));
  });
}
