import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/paced_clock.dart';
import 'package:fmp/ui/common/smooth_progress.dart';
import 'package:fmp/ui/now_playing/spine.dart';
import 'package:material_ui/material_ui.dart';

import '../support/motion.dart';
import '../support/shell.dart';

/// 放歌時畫面多久重畫一次（決定 0134、0144）：視窗裡有玻璃時，畫一格就是整個
/// 視窗重新合成一次，所以守的是格數。真的 CPU 與 GPU 由 `tool/perf.dart` 量。
void main() {
  /// 過 [time]，回傳這段時間有幾格真的重建或重畫了東西；螢幕當成 60 Hz。
  ///
  /// 只重建 `UncontrolledProviderScope`（與它裡面私有的那層）的不算：Riverpod 在 debug 模式每次改
  /// provider 都讓它 `setState` 一次，檢查能不能改，正式版沒有。
  Future<int> framesIn(
    WidgetTester tester,
    Duration time, {
    void Function(Duration elapsed)? onTick,
  }) async {
    const tick = Duration(microseconds: 16667);
    var frames = 0;
    var changed = false;
    debugOnRebuildDirtyWidget = (element, _) => changed |=
        !'${element.widget.runtimeType}'.endsWith('UncontrolledProviderScope');
    debugOnProfilePaint = (_) => changed = true;
    try {
      for (var at = Duration.zero; at < time; at += tick) {
        onTick?.call(at);
        await tester.binding.delayed(tick);
        if (!tester.binding.hasScheduledFrame) continue;
        changed = false;
        await tester.pump();
        if (changed) frames++;
      }
    } finally {
      debugOnRebuildDirtyWidget = null;
      debugOnProfilePaint = null;
    }
    return frames;
  }

  group('PacedClock', () {
    testWidgets('ticks at its own pace, not the display\'s', (tester) async {
      final clock = PacedClock()..running = true;
      var ticks = 0;
      clock.addListener(() => ticks++);
      await tester.binding.delayed(const Duration(milliseconds: 5010));
      expect(ticks, 60);
      expect(clock.value, closeTo(5, .01));
      clock.dispose();
    });

    testWidgets('stops while another app is in front and goes on from where '
        'it stopped', (tester) async {
      final clock = PacedClock()..running = true;
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      await tester.binding.delayed(const Duration(milliseconds: 1010));
      final stopped = clock.value;
      expect(stopped, closeTo(1, .01));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.binding.delayed(const Duration(minutes: 1));
      expect(clock.value, stopped);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(clock.value, stopped);
      await tester.binding.delayed(const Duration(milliseconds: 90));
      expect(clock.value, closeTo(stopped + 1 / 12, .001));
      clock.dispose();
    });
  });

  testWidgets('everything on the shared beat repaints in the same frame', (
    tester,
  ) async {
    final clocks = [PacedClock(), PacedClock()];
    clocks.first.running = true;
    await tester.binding.delayed(const Duration(milliseconds: 40));
    clocks.last.running = true; // 晚一點開始，拍子還是同一個
    final at = [<DateTime>[], <DateTime>[]];
    for (final (i, clock) in clocks.indexed) {
      clock.addListener(() => at[i].add(tester.binding.clock.now()));
    }
    await tester.binding.delayed(const Duration(seconds: 1));
    expect(at.first, hasLength(12));
    expect(at.last, at.first);
    for (final clock in clocks) {
      clock.dispose();
    }
  });

  group('Equalizer', () {
    Future<int> frames(WidgetTester tester, {required bool playing}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(
            brightness: Brightness.dark,
            density: Density.pointer,
          ),
          home: Equalizer(playing: playing, label: 'x'),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      return framesIn(tester, const Duration(seconds: 5));
    }

    testWidgets('repaints 12 times a second, not on every frame', (
      tester,
    ) async {
      expect(await frames(tester, playing: true), inInclusiveRange(55, 61));
    });

    testWidgets('never repaints when paused', (tester) async {
      expect(await frames(tester, playing: false), 0);
    });

    testWidgets('never repaints with reduced motion', (tester) async {
      reduceMotion(tester);
      expect(await frames(tester, playing: true), 0);
    });
  });

  group('the app while playing', () {
    late Directory logDir;
    late Log log;
    late PluginHost host;
    late _FakePlayback playback;

    /// 系統時間被調整了多少；真的過了多久不受影響。
    var clockChange = Duration.zero;

    setUp(() async {
      clockChange = Duration.zero;
      logDir = Directory.systemTemp.createTempSync('fmp_quiet_playback_');
      log = await Log.open(logDir, minimumLevel: LogLevel.debug);
      host = PluginHost(
        bundles: [
          PluginBundle(
            manifest: jsonEncode({
              'id': 'demo',
              'name': 'Demo Source',
              'version': '1.0.0',
              'capabilities': ['search', 'resolveStream'],
              'domains': ['api.example.com'],
              'mediaDomains': ['cdn.example.com'],
            }),
            code: '',
          ),
        ],
        log: log,
      );
    });
    tearDown(() async {
      await host.close();
      await log.close();
      logDir.deleteSync(recursive: true);
    });

    /// 開 App 放一首 [length] 長的歌；播放器一秒回報 5 次位置，像真的後端。
    /// [body] 用 `run` 過時間。
    void playing(
      String name,
      Duration length,
      Future<void> Function(
        WidgetTester tester,
        Future<int> Function(Duration time) run,
      )
      body, {
      Size size = const Size(1280, 800),
    }) {
      testWidgets(name, (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        const channel = MethodChannel('fmp/window');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              ..setMockMethodCallHandler(channel, (call) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        tester.view
          ..physicalSize = size * 2
          ..devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        try {
          final track = Track(
            ref: const TrackRef(pluginId: 'demo', trackId: 't1'),
            title: '晴天',
            author: '某 UP 主',
            duration: length,
          );
          playback = _FakePlayback(track);
          await tester.pumpWidget(
            buildRoot(
              overrides: [
                pluginHostProvider.overrideWith((_) => host),
                playbackProvider.overrideWith(() => playback),
                queueProvider.overrideWith(
                  () => _FakeQueue(Queue.empty.add([track])),
                ),
                progressStopwatchProvider.overrideWithValue(
                  tester.binding.clock.stopwatch,
                ),
                playbackClockProvider.overrideWithValue(
                  () => tester.binding.clock.now().add(clockChange),
                ),
              ],
            ),
          );
          final started = tester.binding.clock.now();
          var reported = -1;
          Future<int> run(Duration time) => framesIn(
            tester,
            time,
            onTick: (_) {
              final position = tester.binding.clock.now().difference(started);
              final report = position.inMilliseconds ~/ 200;
              if (report == reported) return;
              reported = report;
              playback.report(position);
            },
          );
          await run(const Duration(seconds: 2));
          await body(tester, run);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    const long = Duration(hours: 3);
    for (final (name, size) in [
      ('the wide window', const Size(1280, 800)),
      ('the medium window', const Size(800, 600)),
      // 測試字型每個字一樣寬，更窄時「0:02 / 3:00:00」放不下。
      ('a phone-sized window', const Size(560, 844)),
    ]) {
      playing('a 3-hour track repaints $name less than twice a second', long, (
        tester,
        run,
      ) async {
        expect(await run(const Duration(seconds: 10)), lessThan(20));
      }, size: size);
    }

    playing(
      'a 3-hour track repaints the search page less than twice a '
      'second',
      long,
      (tester, run) async {
        await openSearch(tester);
        await run(const Duration(seconds: 2));
        expect(await run(const Duration(seconds: 10)), lessThan(20));
      },
    );

    for (final change in const [Duration(hours: 1), Duration(hours: -1)]) {
      playing(
        'the progress does not jump when the system time changes by '
        '${change.inHours} h',
        const Duration(seconds: 30),
        (tester, run) async {
          final progress = tester.widget<Spine>(find.byType(Spine)).progress;
          final before = progress.value;
          clockChange = change;
          // 下一次回報之前。
          await tester.binding.delayed(const Duration(milliseconds: 100));
          expect(progress.value, greaterThan(before));
          expect(progress.value, closeTo(before + .1 / 30, .003));
        },
      );
    }

    playing(
      'the progress moves one physical pixel at a time between the '
      'reports',
      const Duration(seconds: 200),
      (tester, run) async {
        final spine = tester.widget<Spine>(find.byType(Spine));
        final pixels = tester.getSize(find.byType(Spine)).width * 2;
        final steps = <double>[];
        var last = spine.progress.value;
        void moved() {
          steps.add((spine.progress.value - last) * pixels);
          last = spine.progress.value;
        }

        spine.progress.addListener(moved);
        await run(const Duration(seconds: 10));
        spine.progress.removeListener(moved);

        // 10 秒是全長的二十分之一。
        expect(steps.length, closeTo(pixels / 20, 2));
        expect(steps, everyElement(closeTo(1, .01)));
      },
    );
  });
}

class _FakePlayback extends Playback {
  _FakePlayback(this._track);

  final Track _track;

  void report(Duration position) => state = PlaybackState(
    track: _track,
    status: PlaybackStatus.playing,
    position: position,
    duration: _track.duration,
  );

  @override
  PlaybackState? build() => PlaybackState(
    track: _track,
    status: PlaybackStatus.playing,
    duration: _track.duration,
  );

  @override
  void preloadNext(Track? track) {}
}

class _FakeQueue extends QueueController {
  _FakeQueue(this._initial);

  final Queue _initial;

  @override
  Queue build() => _initial;
}
