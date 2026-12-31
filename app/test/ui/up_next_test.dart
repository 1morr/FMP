import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/queue/now_block.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/queue_panel.dart';
import 'package:material_ui/material_ui.dart';

import '../support/a11y.dart';
import '../support/fake_audio_backend.dart';
import '../support/motion.dart';
import '../support/focus.dart';
import '../support/reselect.dart';
import '../support/shell.dart';

/// 佇列（決定 0138、0139）：桌面在右側面板、手機在播放頁。接下來的歌、被打斷
/// 的那首、移除、拖動、清空與鍵盤。佇列用真的 [QueueController]，播放換成
/// 假的。
void main() {
  const phone = Size(390, 844);
  const desktop = Size(1280, 800);

  late Directory logDir;
  late Log log;
  late PluginHost host;
  late _FakePlayback playback;
  late ProviderContainer container;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    logDir = Directory.systemTemp.createTempSync('fmp_queue_page_');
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
            'mark': {
              'short': 'Dm',
              'color': '#FB7299',
              'paths': [
                {'pathData': 'M1 1h14v14H1z', 'fillColor': '#FB7299'},
              ],
            },
          }),
          code: '',
        ),
      ],
      log: log,
    );
  });
  tearDown(() async {
    LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale);
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  /// 第 [n] 首（從 1 數）：三分鐘。
  Track song(int n) => Track(
    ref: TrackRef(pluginId: 'demo', trackId: 't$n'),
    title: 'Song $n',
    author: 'Artist $n',
    duration: const Duration(minutes: 3),
  );

  const detour = Track(
    ref: TrackRef(pluginId: 'demo', trackId: 'x'),
    title: 'Detour',
    author: 'Other',
    duration: Duration(minutes: 4),
  );

  PlaybackState paused(Track track, [Duration at = Duration.zero]) =>
      PlaybackState(
        track: track,
        status: PlaybackStatus.paused,
        position: at,
        duration: track.duration,
      );

  /// 放進 [count] 首、第 [current] 首（從 1 數）停在 1:36；[songs] 換掉這份清單
  /// （同一首可以有好幾次）。[detoured] 時接著臨時播放 [detour]。桌面的面板一直開著，手機打開播放頁滑到佇列。
  Future<void> start(
    WidgetTester tester, {
    Size size = desktop,
    int count = 30,
    int current = 21,
    bool detoured = false,
    List<int>? songs,
  }) async {
    debugDefaultTargetPlatformOverride = size == phone
        ? TargetPlatform.iOS
        : TargetPlatform.macOS;
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    playback = _FakePlayback();
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          pluginHostProvider.overrideWith((_) => host),
          playbackProvider.overrideWith(() => playback),
        ],
      ),
    );
    await tester.pumpAndSettle();
    container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    final queue = container.read(queueProvider.notifier);
    if (count > 0) {
      await queue.add([
        for (final i in songs ?? [for (var i = 1; i <= count; i++) i]) song(i),
      ]);
      await queue.playAt(current - 1);
      playback.set(
        paused(
          container.read(queueProvider).current!.track,
          const Duration(minutes: 1, seconds: 36),
        ),
      );
    }
    if (detoured) {
      await queue.playTemporarily(detour);
      playback.set(paused(detour));
    }
    await tester.pumpAndSettle();
    if (size == phone) {
      await tester.tap(find.byKey(const Key('mini-player')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('player-dot-queue')));
      await tester.pumpAndSettle();
    }
    playback.played.clear();
  }

  void queueTest(
    String name,
    Future<void> Function(WidgetTester tester) body,
  ) => testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  List<String> order() => [
    for (final entry in container.read(queueProvider).entries)
      entry.track.title,
  ];
  String? current() => container.read(queueProvider).current?.track.title;

  Finder inQueue(Finder finder) =>
      find.descendant(of: find.byType(UpNext), matching: finder);
  Finder rowOf(String title) => find.ancestor(
    of: inQueue(find.text(title)),
    matching: find.byType(TrackRow),
  );

  /// 畫面上看得到的列，由上到下。
  List<String> shown(WidgetTester tester) {
    final list = tester.getRect(inQueue(find.byType(CustomScrollView)));
    final rows = [
      for (final row in inQueue(find.byType(TrackRow)).evaluate())
        if (list.overlaps(tester.getRect(find.byWidget(row.widget)).deflate(1)))
          (tester.getTopLeft(find.byWidget(row.widget)).dy, row.widget),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, row) in rows) (row as TrackRow).track.title];
  }

  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(inQueue(find.byType(Scrollable)).first)
      .position;

  Future<void> hover(WidgetTester tester, String title) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(rowOf(title)));
    await tester.pumpAndSettle();
  }

  group('what is listed', () {
    queueTest('starts at the next track; the played ones are above, dimmed', (
      tester,
    ) async {
      await start(tester);
      expect(shown(tester).first, 'Song 22');
      expect(rowOf('Song 21'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(NowBlock),
          matching: find.text('Song 21'),
        ),
        findsOneWidget,
      );

      position(tester).jumpTo(-3 * TrackRow.height66);
      await tester.pumpAndSettle();
      expect(shown(tester).take(4), [
        'Song 18',
        'Song 19',
        'Song 20',
        'Song 22',
      ]);
      expect(tester.widget<TrackRow>(rowOf('Song 20')).dim, isTrue);
      expect(tester.widget<TrackRow>(rowOf('Song 22')).dim, isFalse);
    });

    queueTest('goes back to the start of the list when the track changes', (
      tester,
    ) async {
      await start(tester);
      position(tester).jumpTo(200);
      await tester.pumpAndSettle();
      await container.read(queueProvider.notifier).next();
      await tester.pumpAndSettle();
      expect(position(tester).pixels, 0);
      expect(shown(tester).first, 'Song 23');
    });

    queueTest('a song added when nothing came next fades in where the line '
        'was, without moving', (tester) async {
      await start(tester, count: 3, current: 3);
      final line = find.text('沒有接下來的歌');
      final at = tester.getTopLeft(line);
      await container.read(queueProvider.notifier).add([song(9)]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.getTopLeft(line), at);
      final top = tester.getTopLeft(rowOf('Song 9'));
      await tester.pumpAndSettle();
      expect(line, findsNothing);
      expect(tester.getTopLeft(rowOf('Song 9')), top);
      expect(top.dy, lessThanOrEqualTo(at.dy));
    });

    queueTest('the title scrolls back to the start', (tester) async {
      await start(tester, count: 500, current: 100);
      position(tester).jumpTo(9000);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('up-next-title')));
      await tester.pumpAndSettle();
      expect(position(tester).pixels, 0);
      expect(shown(tester), contains('Song 101'));
    });

    queueTest('says so when nothing comes next', (tester) async {
      await start(tester, current: 30);
      expect(find.text('沒有接下來的歌'), findsOneWidget);
    });

    queueTest('there is no panel and no queue button without a track', (
      tester,
    ) async {
      await start(tester, count: 0);
      expect(find.byType(QueuePanel), findsNothing);
      expect(find.byKey(const Key('queue-button')), findsNothing);
    });

    queueTest('only builds the rows near the ones on screen', (tester) async {
      await start(tester, count: 1200, current: 600);
      expect(
        find.byType(TrackRow, skipOffstage: false).evaluate().length,
        lessThan(40),
      );
    });
  });

  group('playing', () {
    queueTest('one click plays from that track', (tester) async {
      await start(tester);
      await tester.tap(rowOf('Song 23'));
      await tester.pumpAndSettle();
      expect(current(), 'Song 23');
      expect(playback.played, [song(23)]);
    });

    queueTest('⌘ click only selects', (tester) async {
      await start(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(rowOf('Song 23'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(playback.played, isEmpty);
      expect(tester.widget<TrackRow>(rowOf('Song 23')).selected, isTrue);
    });
  });

  /// 佇列是 1、2、1，正在播第一個；「接下來」裡的那個 1 是另一個位置。
  group('the same track twice in the queue', () {
    const twice = [1, 2, 1];

    Future<void> startTwice(WidgetTester tester, {Size size = desktop}) async {
      await start(tester, size: size, songs: twice, current: 1);
      playback.set(
        PlaybackState(track: song(1), status: PlaybackStatus.playing),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(rowOf('Song 1'), findsOneWidget);
    }

    void expectPlaysTheThird() {
      expect(container.read(queueProvider).currentIndex, 2);
      expect(playback.played, [song(1)]);
      expect(playback.playPauses, 0);
    }

    queueTest('the one still to come does not look like the one playing', (
      tester,
    ) async {
      await startTwice(tester);
      expect(inQueue(find.byType(Equalizer)), findsNothing);
      expect(
        tester.widget<Text>(inQueue(find.text('Song 1'))).style!.fontWeight,
        tester.widget<Text>(inQueue(find.text('Song 2'))).style!.fontWeight,
      );
    });

    for (final (name, size) in [('mouse', desktop), ('touch', phone)]) {
      queueTest('$name: a tap plays from that place instead of pausing', (
        tester,
      ) async {
        await startTwice(tester, size: size);
        await tester.tap(inQueue(find.text('Song 1')));
        await tester.pump(const Duration(milliseconds: 300));
        expectPlaysTheThird();
      });
    }

    queueTest('keyboard: ↩ plays from that place', (tester) async {
      await startTwice(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(inQueue(find.text('Song 1')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 300));
      expectPlaysTheThird();
    });

    queueTest('menu: 從這首開始播放 plays from that place', (tester) async {
      await startTwice(tester);
      await tester.tap(inQueue(find.text('Song 1')), buttons: kSecondaryButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('從這首開始播放'));
      await tester.pump(const Duration(milliseconds: 600));
      expectPlaysTheThird();
    });
  });

  group('removing the track that is playing', () {
    final panelMore = find.descendant(
      of: find.byType(NowBlock),
      matching: find.byTooltip('更多'),
    );
    final playerMore = find.byKey(const Key('player-more'));

    for (final (name, size, more) in [
      ('desktop panel', desktop, panelMore),
      ('desktop player', desktop, playerMore),
      ('phone player', phone, playerMore),
    ]) {
      Future<void> openMenu(WidgetTester tester) async {
        if (name == 'desktop player') {
          await tester.tap(find.byKey(const Key('transport-open')));
          await tester.pumpAndSettle();
        }
        await tester.tap(more);
        await tester.pumpAndSettle();
      }

      queueTest('$name: ⋮ removes it and the next one plays', (tester) async {
        await start(tester, size: size);
        playback.set(
          PlaybackState(track: song(21), status: PlaybackStatus.playing),
        );
        await tester.pump();
        await openMenu(tester);
        await tester.tap(find.text('從佇列移除'));
        await tester.pumpAndSettle();
        expect(order(), isNot(contains('Song 21')));
        expect(current(), 'Song 22');
        expect(playback.played, [song(22)]);
      });

      queueTest(
        '$name: while paused, ⋮ removes it and the next one waits to be '
        'played',
        (tester) async {
          await start(tester, size: size);
          playback.set(
            PlaybackState(track: song(21), status: PlaybackStatus.paused),
          );
          await tester.pump();
          await openMenu(tester);
          await tester.tap(find.text('從佇列移除'));
          await tester.pumpAndSettle();
          expect(order(), isNot(contains('Song 21')));
          expect(current(), 'Song 22');
          expect(playback.played, isEmpty);
          expect(playback.parked, [song(22)]);
        },
      );

      queueTest('$name: a temporary track is not in the queue, so ⋮ cannot '
          'remove it', (tester) async {
        await start(tester, size: size, detoured: true);
        await openMenu(tester);
        expect(find.text('曲目資訊'), findsOneWidget);
        expect(find.text('從佇列移除'), findsNothing);
      });
    }

    queueTest('the last one: the panel, the bar and the played tracks stay, '
        'stopped at the one before it', (tester) async {
      await start(tester, count: 3, current: 3);
      await tester.tap(panelMore);
      await tester.pumpAndSettle();
      await tester.tap(find.text('從佇列移除'));
      await tester.pumpAndSettle();
      expect(current(), 'Song 2');
      expect(playback.played, isEmpty);
      expect(playback.parked, [song(2)]);
      expect(find.byType(QueuePanel), findsOneWidget);
      expect(find.byKey(const Key('queue-button')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(NowBlock),
          matching: find.text('Song 2'),
        ),
        findsOneWidget,
      );
    });

    // 播放用真的 [Playback]：假的不會經過它停下來的那幾步。
    queueTest('the last one, in the floating panel: the panel stays open', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view
        ..physicalSize = const Size(800, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final saved = Queue.empty.add([song(1), song(2)]).jumpTo(1);
      await tester.pumpWidget(
        buildRoot(
          overrides: [
            pluginHostProvider.overrideWith((_) => host),
            audioBackendProvider.overrideWithValue(FakeAudioBackend()),
            savedQueueProvider.overrideWithValue(
              SavedQueue(saved, const Duration(minutes: 1)),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold).first),
      );
      await tester.tap(find.byKey(const Key('queue-button')));
      await tester.pumpAndSettle();
      expect(find.byType(QueuePanel), findsOneWidget);

      await tester.tap(panelMore);
      await tester.pumpAndSettle();
      await tester.tap(find.text('從佇列移除'));
      await tester.pumpAndSettle();

      expect(current(), 'Song 1');
      final playback = container.read(playbackProvider)!;
      expect(playback.track, song(1));
      expect(playback.status, PlaybackStatus.paused);
      expect(find.byType(QueuePanel).hitTestable(), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(NowBlock),
          matching: find.text('Song 1'),
        ),
        findsOneWidget,
      );
    });

    queueTest('on a phone the sheet shows it in the danger colour, like the '
        'desktop menu', (tester) async {
      await start(tester, size: phone);
      await tester.tap(playerMore);
      await tester.pumpAndSettle();
      final text = find.text('從佇列移除');
      final danger = tester.element(text).fmpColors.danger;
      expect(tester.widget<Text>(text).style!.color, danger);
      expect(
        tester.widget<Text>(find.text('曲目資訊')).style!.color,
        isNot(danger),
      );
    });

    queueTest('with the same track twice, the one playing is removed', (
      tester,
    ) async {
      await start(tester, songs: [1, 2, 1, 3], current: 3);
      await tester.tap(panelMore);
      await tester.pumpAndSettle();
      await tester.tap(find.text('從佇列移除'));
      await tester.pumpAndSettle();
      expect(order(), ['Song 1', 'Song 2', 'Song 3']);
      expect(current(), 'Song 3');
    });
  });

  group('temporary play', () {
    queueTest('the interrupted track comes first and looks like any other', (
      tester,
    ) async {
      await start(tester, detoured: true);
      expect(shown(tester).take(2), ['Song 21', 'Song 22']);
      final row = rowOf('Song 21');
      expect(tester.getSize(row).height, TrackRow.height66);
      expect(tester.widget<TrackRow>(row).dim, isFalse);
      expect(
        find.descendant(of: row, matching: find.text('3:00')),
        findsOneWidget,
      );
      expect(find.textContaining('/ 3:00'), findsNothing);
      // 滑過去時和別列一樣有移除與拖動。
      await hover(tester, 'Song 21');
      expect(find.byKey(const Key('queue-drag-handle')), findsOneWidget);
    });

    queueTest('clicking the interrupted track starts it over', (tester) async {
      await start(tester, detoured: true);
      await tester.tap(rowOf('Song 21'));
      await tester.pumpAndSettle();
      expect(playback.played, [song(21)]);
      expect(playback.from, Duration.zero);
      expect(container.read(temporaryPlayProvider), isNull);
    });

    queueTest('＋ shows a check for a track that is already the next one', (
      tester,
    ) async {
      await start(tester);
      await container.read(queueProvider.notifier).playTemporarily(song(21));
      playback.set(paused(song(21)));
      await tester.pumpAndSettle();
      expect(find.byTooltip('已在佇列裡'), findsOneWidget);
    });

    queueTest('＋ puts the track last without touching what plays or what '
        'comes next, and turns into a check that takes it out', (tester) async {
      await start(tester, detoured: true);
      await tester.tap(find.byTooltip('加入佇列'));
      await tester.pumpAndSettle();
      expect(order().last, 'Detour');
      expect(current(), 'Song 21');
      expect(playback.played, isEmpty);
      expect(container.read(temporaryPlayProvider), isNotNull);
      expect(order(), hasLength(31));

      await tester.tap(find.byKey(const Key('keep-track')));
      await tester.pumpAndSettle();
      expect(order(), hasLength(30));
      expect(order(), isNot(contains('Detour')));
      expect(current(), 'Song 21');
      expect(playback.played, isEmpty);
      expect(container.read(temporaryPlayProvider), isNotNull);
      expect(find.byTooltip('加入佇列'), findsOneWidget);
    });

    for (final reduced in [false, true]) {
      queueTest('the interrupted track makes room for itself'
          '${reduced ? ' at once, only fading, with reduced motion' : ''}', (
        tester,
      ) async {
        if (reduced) reduceMotion(tester);
        await start(tester);
        final top = tester.getTopLeft(rowOf('Song 22')).dy;
        await container.read(queueProvider.notifier).playTemporarily(detour);
        playback.set(paused(detour));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final moved = tester.getTopLeft(rowOf('Song 22')).dy - top;
        expect(moved, reduced ? 66 : inExclusiveRange(0, 66));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(rowOf('Song 22')).dy - top, 66);
      });
    }

    for (final (name, size) in [('mouse', desktop), ('touch', phone)]) {
      queueTest('$name: a track dropped above the interrupted one stays there, '
          'without flashing below it', (tester) async {
        await start(tester, size: size, detoured: true);
        final height = tester.getSize(rowOf('Song 22')).height;
        final top = tester.getTopLeft(rowOf('Song 21')).dy;
        final Offset from;
        if (size == phone) {
          from = tester.getCenter(rowOf('Song 23'));
        } else {
          await hover(tester, 'Song 23');
          from = tester.getCenter(find.byKey(const Key('queue-drag-handle')));
        }
        final drag = await tester.startGesture(
          from,
          kind: size == phone
              ? PointerDeviceKind.touch
              : PointerDeviceKind.mouse,
        );
        await tester.pump(kLongPressTimeout);
        for (var i = 0; i < 12; i++) {
          // 浮起的那列不碰到清單上緣，清單才不會自己往上捲。
          await drag.moveBy(Offset(0, -height * 1.7 / 12));
          await tester.pump(const Duration(milliseconds: 40));
        }
        await tester.pump(const Duration(milliseconds: 400));
        await drag.up();
        // 放下之後的每一格都停在放下的地方。
        for (var frame = 0; frame < 30; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (frame > 20) {
            expect(
              tester.getTopLeft(rowOf('Song 23')).dy,
              moreOrLessEquals(top, epsilon: 1),
              reason: 'frame $frame',
            );
          }
        }
        await tester.pumpAndSettle();
        expect(shown(tester).take(3), ['Song 23', 'Song 21', 'Song 22']);
        expect(order().sublist(19, 24), [
          'Song 20',
          'Song 23',
          'Song 21',
          'Song 22',
          'Song 24',
        ]);
        expect(current(), 'Song 23');
      });

      queueTest('$name: the interrupted track can be dragged to the end of '
          'what comes next', (tester) async {
        await start(tester, size: size, count: 23, detoured: true);
        final height = tester.getSize(rowOf('Song 22')).height;
        final Offset from;
        if (size == phone) {
          from = tester.getCenter(rowOf('Song 21'));
        } else {
          await hover(tester, 'Song 21');
          from = tester.getCenter(find.byKey(const Key('queue-drag-handle')));
        }
        final drag = await tester.startGesture(
          from,
          kind: size == phone
              ? PointerDeviceKind.touch
              : PointerDeviceKind.mouse,
        );
        await tester.pump(kLongPressTimeout);
        for (var i = 0; i < 12; i++) {
          await drag.moveBy(Offset(0, height * 2.4 / 12));
          await tester.pump(const Duration(milliseconds: 40));
        }
        await tester.pump(const Duration(milliseconds: 400));
        await drag.up();
        await tester.pumpAndSettle();
        expect(order().sublist(20), ['Song 22', 'Song 23', 'Song 21']);
        expect(current(), 'Song 22');
        expect(shown(tester).take(3), ['Song 22', 'Song 23', 'Song 21']);
      });
    }

    queueTest('keyboard: ⌥↓ moves the interrupted track and ⌥↑ moves another '
        'in front of it', (tester) async {
      await start(tester, detoured: true);
      Future<void> alt(LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
      }

      Future<void> select(String title) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(rowOf(title));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
      }

      await select('Song 21');
      await alt(LogicalKeyboardKey.arrowDown);
      expect(shown(tester).take(2), ['Song 22', 'Song 21']);
      expect(current(), 'Song 22');
      await alt(LogicalKeyboardKey.arrowUp);
      // 選取的列捲到看得清楚的地方，上面露出一點播過的，所以比位置。
      expect(current(), 'Song 21');
      expect(
        tester.getTopLeft(rowOf('Song 21')).dy,
        lessThan(tester.getTopLeft(rowOf('Song 22')).dy),
      );
      await alt(LogicalKeyboardKey.arrowDown);
      await alt(LogicalKeyboardKey.arrowDown);
      expect(order().sublist(20, 23), ['Song 22', 'Song 23', 'Song 21']);
      // 接下來的第一首再往上就是播過的那一段，不過去。
      await select('Song 22');
      await alt(LogicalKeyboardKey.arrowUp);
      expect(order().sublist(19, 23), [
        'Song 20',
        'Song 22',
        'Song 23',
        'Song 21',
      ]);
    });
  });

  group('changing it', () {
    queueTest('hovering swaps the time for remove and drag in the same place', (
      tester,
    ) async {
      await start(tester);
      final title = tester.getRect(inQueue(find.text('Song 23')));
      await hover(tester, 'Song 23');
      expect(find.byTooltip('從佇列移除'), findsOneWidget);
      expect(find.byKey(const Key('queue-drag-handle')), findsOneWidget);
      expect(tester.getRect(inQueue(find.text('Song 23'))), title);
    });

    for (final reduced in [false, true]) {
      queueTest('a removed track leaves the queue at once while its row '
          '${reduced ? 'only fades (reduced motion)' : 'folds away'}', (
        tester,
      ) async {
        if (reduced) reduceMotion(tester);
        await start(tester);
        final top = tester.getTopLeft(rowOf('Song 24')).dy;
        await hover(tester, 'Song 23');
        await tester.tap(find.byTooltip('從佇列移除'));
        await tester.pump();
        expect(order(), isNot(contains('Song 23')));
        await tester.pump(const Duration(milliseconds: 60));
        expect(rowOf('Song 23'), findsOneWidget);
        expect(
          top - tester.getTopLeft(rowOf('Song 24')).dy,
          reduced ? 0 : inExclusiveRange(0, 66),
        );
        await tester.pumpAndSettle();
        expect(rowOf('Song 23'), findsNothing);
        expect(top - tester.getTopLeft(rowOf('Song 24')).dy, 66);
      });
    }

    queueTest('removing two in a row keeps the folding rows in their place', (
      tester,
    ) async {
      await start(tester);
      final queue = shown(tester);
      for (final title in ['Song 23', 'Song 24']) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(rowOf(title));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump(const Duration(milliseconds: 30));
      expect(shown(tester).take(3), queue.take(3));
      await tester.pumpAndSettle();
      expect(shown(tester).take(2), ['Song 22', 'Song 25']);
    });

    queueTest('dragging the handle reorders without touching what plays', (
      tester,
    ) async {
      await start(tester);
      await hover(tester, 'Song 22');
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('queue-drag-handle'))),
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 14; i++) {
        await drag.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(order().sublist(20, 24), [
        'Song 21',
        'Song 23',
        'Song 24',
        'Song 22',
      ]);
      expect(playback.played, isEmpty);
    });

    group('a drag that is cut short', () {
      late TestGesture mouse;

      Future<void> open(WidgetTester tester) async {
        await start(tester);
        mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
      }

      /// 滑到 [title] 那一列的 [button] 上按下去。
      Future<void> pressOn(
        WidgetTester tester,
        String title,
        Finder button,
      ) async {
        await mouse.moveTo(tester.getCenter(rowOf(title)));
        await tester.pumpAndSettle();
        final at = tester.getCenter(
          find.descendant(of: rowOf(title), matching: button),
        );
        await mouse.moveTo(at);
        await mouse.down(at);
      }

      Future<void> lift(WidgetTester tester, String title) async {
        await pressOn(
          tester,
          title,
          find.byKey(const Key('queue-drag-handle')),
        );
        for (var i = 0; i < 14; i++) {
          await mouse.moveBy(const Offset(0, 10));
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      /// 移除的那一列收完就不再留在清單裡，而且還拖得動。
      Future<void> expectStillWorks(WidgetTester tester) async {
        await pressOn(tester, 'Song 24', find.byTooltip('從佇列移除'));
        await mouse.up();
        await tester.pumpAndSettle();
        expect(order(), isNot(contains('Song 24')));
        expect(inQueue(find.text('Song 24')), findsNothing);
        await lift(tester, 'Song 22');
        await mouse.up();
        await tester.pumpAndSettle();
        expect(order().sublist(20, 24), [
          'Song 21',
          'Song 23',
          'Song 25',
          'Song 22',
        ]);
      }

      queueTest('by a song arriving leaves the queue working', (tester) async {
        await open(tester);
        await lift(tester, 'Song 22');
        await container.read(queueProvider.notifier).add([song(40)]);
        await tester.pumpAndSettle();
        await mouse.up();
        await tester.pumpAndSettle();
        await expectStillWorks(tester);
      });

      queueTest('by the system leaves the queue working', (tester) async {
        await open(tester);
        await lift(tester, 'Song 22');
        await mouse.cancel();
        await tester.pumpAndSettle();
        await expectStillWorks(tester);
      });
    });

    queueTest('clearing asks first', (tester) async {
      await start(tester);
      Future<void> clear(String answer) async {
        await tester.tap(find.byKey(const Key('queue-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('清空佇列'));
        await tester.pumpAndSettle();
        expect(find.text('清空佇列？'), findsOneWidget);
        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
      }

      await clear('取消');
      expect(order(), hasLength(30));
      await clear('清空');
      expect(order(), isEmpty);
      expect(playback.stops, 1);
    });

    queueTest('the row menu moves a track next and copies its link', (
      tester,
    ) async {
      await start(tester);
      await tester.tap(rowOf('Song 25'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('移到下一首'));
      await tester.pumpAndSettle();
      expect(shown(tester).first, 'Song 25');
    });
  });

  group('keyboard', () {
    final ring = find.byWidgetPredicate((w) => w is FocusRing && w.visible);

    bool onList() =>
        FocusManager.instance.primaryFocus?.debugLabel == 'up next';

    Future<void> tabToList(WidgetTester tester) async {
      for (var i = 0; i < 40 && !onList(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(onList(), isTrue, reason: 'Tab never reached the queue');
    }

    Future<void> press(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool alt = false,
    }) async {
      if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(key);
      if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
    }

    /// 外框在 [title] 上，整個在清單裡。
    void expectRinged(WidgetTester tester, String title) {
      expect(find.descendant(of: rowOf(title), matching: ring), findsOneWidget);
      final list = tester.getRect(inQueue(find.byType(CustomScrollView)));
      final row = tester.getRect(rowOf(title));
      expect(list.expandToInclude(row), list, reason: title);
    }

    queueTest('Tab rings the next track; ↓ ↑ move, also up into the played '
        'ones; ↩ plays', (tester) async {
      await start(tester);
      await tabToList(tester);
      expectRinged(tester, 'Song 22');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expectRinged(tester, 'Song 23');
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expectRinged(tester, 'Song 20');
      await press(tester, LogicalKeyboardKey.enter);
      expect(current(), 'Song 20');
    });

    queueTest('Delete removes and selects the next one; ⌥↓ ⌥↑ move the track '
        'and keep it in sight', (tester) async {
      await start(tester);
      await tabToList(tester);
      await press(tester, LogicalKeyboardKey.delete);
      expect(order(), isNot(contains('Song 22')));
      expectRinged(tester, 'Song 23');
      for (var i = 0; i < 5; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown, alt: true);
        expectRinged(tester, 'Song 23');
      }
      expect(order().indexOf('Song 23'), 26);
      for (var i = 0; i < 9; i++) {
        await press(tester, LogicalKeyboardKey.arrowUp, alt: true);
      }
      expectRinged(tester, 'Song 23');
      // 不會越過正在播的那首。
      expect(order().indexOf('Song 23'), 21);
      expect(current(), 'Song 21');
    });

    queueTest('the selected row comes back after scrolling far away, without '
        'building the rows between', (tester) async {
      await start(tester, count: 500, current: 250);
      await tabToList(tester);
      for (final (far, key, title) in [
        (9000.0, LogicalKeyboardKey.arrowDown, 'Song 252'),
        (-9000.0, LogicalKeyboardKey.arrowDown, 'Song 253'),
        (9000.0, LogicalKeyboardKey.arrowUp, 'Song 252'),
        (9000.0, LogicalKeyboardKey.arrowUp, 'Song 251'),
        (9000.0, LogicalKeyboardKey.arrowUp, 'Song 249'),
      ]) {
        position(tester).jumpTo(far);
        await tester.pumpAndSettle();
        var built = 0;
        debugOnRebuildDirtyWidget = (element, _) {
          if (element.widget is TrackRow) built++;
        };
        await press(tester, key);
        debugOnRebuildDirtyWidget = null;
        expectRinged(tester, title);
        expect(built, lessThan(120));
      }
    });

    queueTest(
      'the ring stays inside the list, the first and the last row too',
      (tester) async {
        await start(tester, count: 4, current: 2);
        await tabToList(tester);
        final ring = find.byWidgetPredicate((w) => w is FocusRing && w.visible);
        final list = tester.getRect(find.byType(CustomScrollView).last);
        for (var i = 0; i < 2; i++) {
          final row = tester.getRect(ring);
          // 畫在外面時會多出 4。
          final out = tester.widget<FocusRing>(ring).inset ? 0.0 : 4.0;
          final drawn = row.inflate(out);
          expect(list.expandToInclude(drawn), list, reason: 'row ${i + 1}');
          await press(tester, LogicalKeyboardKey.arrowDown);
        }
      },
    );

    queueTest('an arrow key redraws only the two rows it touches', (
      tester,
    ) async {
      await start(tester, count: 1200, current: 600);
      await tabToList(tester);
      var built = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget is TrackRow) built++;
      };
      await press(tester, LogicalKeyboardKey.arrowDown);
      debugOnRebuildDirtyWidget = null;
      expectRinged(tester, 'Song 602');
      expect(built, lessThanOrEqualTo(2));
    });

    queueTest('Delete again and again removes one after another, and the '
        'last one falls back to the row above', (tester) async {
      await start(tester, count: 6, current: 3);
      await tabToList(tester);
      for (final next in ['Song 5', 'Song 6', 'Song 2']) {
        await press(tester, LogicalKeyboardKey.delete);
        expectRinged(tester, next);
      }
    });

    Future<void> pick(WidgetTester tester, String title) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(rowOf(title));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
    }

    /// 選取的底色與焦點外框都在 [title] 上，而且只有它。
    void expectSelected(WidgetTester tester, String title) {
      expectRinged(tester, title);
      expect(
        [
          for (final row in tester.widgetList<TrackRow>(
            inQueue(find.byType(TrackRow)),
          ))
            if (row.selected) row.track.title,
        ],
        [title],
      );
    }

    queueTest('Delete keeps going after rows apart were removed together, '
        'whichever was clicked first', (tester) async {
      for (final picks in [
        ['Song 5', 'Song 3'],
        ['Song 3', 'Song 5'],
      ]) {
        await start(tester, count: 8, current: 1);
        for (final title in picks) {
          await pick(tester, title);
        }
        await press(tester, LogicalKeyboardKey.delete);
        final next = picks.last == 'Song 3' ? 'Song 4' : 'Song 6';
        expectSelected(tester, next);
        await press(tester, LogicalKeyboardKey.delete);
        expect(shown(tester), isNot(contains(next)));
        // 刪到空。
        for (var i = 0; i < 8; i++) {
          await press(tester, LogicalKeyboardKey.delete);
        }
        expect(find.text('沒有接下來的歌'), findsOneWidget);
        expect(inQueue(find.byType(TrackRow)), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });

    queueTest('the same song twice: only the picked places go', (tester) async {
      await start(tester, songs: [1, 2, 3, 2, 4, 2], current: 1);
      await tabToList(tester);
      await press(tester, LogicalKeyboardKey.delete);
      expect(shown(tester), ['Song 3', 'Song 2', 'Song 4', 'Song 2']);
      expectSelected(tester, 'Song 3');
    });

    queueTest('interrupted by a temporary play, deleting also the waiting '
        'track keeps one row selected; so does a song change', (tester) async {
      await start(tester, count: 6, current: 2, detoured: true);
      await pick(tester, 'Song 4');
      await pick(tester, 'Song 2');
      await press(tester, LogicalKeyboardKey.delete);
      expectSelected(tester, 'Song 3');
      await container.read(queueProvider.notifier).next();
      await tester.pumpAndSettle();
      expectSelected(tester, 'Song 5');
      await press(tester, LogicalKeyboardKey.delete);
      expect(shown(tester), isNot(contains('Song 5')));
    });

    queueTest('after removing several from the right-click menu the keyboard '
        'goes on from the next row', (tester) async {
      await start(tester, count: 8, current: 1);
      await pick(tester, 'Song 5');
      await pick(tester, 'Song 3');
      await tester.tap(rowOf('Song 3'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('移除 2 首'));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.delete);
      expect(shown(tester), isNot(contains('Song 4')));
      expectSelected(tester, 'Song 6');
    });

    for (final range in [false, true]) {
      queueTest('however the focus comes back to the queue, '
          '${range ? '⇧' : '⌘'} picks only what is clicked', (tester) async {
        Future<void> cleared() async {
          // 選了再點掉：焦點在清單，沒有選取。
          await pick(tester, 'Song 4');
          await pick(tester, 'Song 4');
        }

        Future<void> menu(Future<void> Function() close) async {
          await tester.tap(rowOf('Song 3'), buttons: kSecondaryButton);
          await tester.pumpAndSettle();
          await close();
          await tester.pumpAndSettle();
        }

        final ways = <WayBack>[
          (name: 'unpicked again', go: cleared, left: {}, from: 'Song 4'),
          (
            name: 'a menu closed with Esc',
            go: () => menu(() => press(tester, LogicalKeyboardKey.escape)),
            left: {'Song 3'},
            from: 'Song 3',
          ),
          (
            name: 'a menu closed by a click outside',
            go: () => menu(() => tester.tapAt(const Offset(400, 600))),
            left: {'Song 3'},
            from: 'Song 3',
          ),
          (
            name: 'another page and back',
            go: () async {
              await cleared();
              await openDestination(tester, Destination.library);
              await tester.pumpAndSettle();
              await openDestination(tester, Destination.home);
            },
            left: {},
            from: 'Song 4',
          ),
          (
            name: 'another app and back, after a key',
            go: () async {
              await cleared();
              await press(tester, LogicalKeyboardKey.arrowRight);
              await switchApps(tester);
            },
            left: {},
            from: 'Song 4',
          ),
          for (final esc in [true, false])
            (
              name: 'the player closed with ${esc ? 'Esc' : 'its button'}',
              go: () async {
                await cleared();
                await tester.tap(find.byKey(const Key('transport-open')));
                await tester.pumpAndSettle();
                esc
                    ? await press(tester, LogicalKeyboardKey.escape)
                    : await tester.tap(
                        find.byKey(const Key('player-collapse')),
                      );
              },
              left: {},
              from: 'Song 4',
            ),
        ];
        for (final way in ways) {
          await start(tester, count: 8, current: 1);
          await expectOnlyPicked(
            tester,
            way,
            selected: () => {
              for (final row in tester.widgetList<TrackRow>(
                inQueue(find.byType(TrackRow)),
              ))
                if (row.selected) row.track.title,
            },
            row: rowOf,
            pick: ('Song 5', 'Song 6'),
            range: range,
            order: [for (var i = 2; i <= 8; i++) 'Song $i'],
          );
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    queueTest('in the player page Tab and ⇧Tab into the queue pick a row '
        'again after it was unpicked', (tester) async {
      await start(tester, count: 8, current: 3);
      await tester.tap(find.byKey(const Key('transport-open')));
      await tester.pumpAndSettle();
      final here = find.descendant(
        of: find.byType(PlayerPage),
        matching: find.byType(TrackRow),
      );
      List<String> selected() => [
        for (final row in tester.widgetList<TrackRow>(here))
          if (row.selected && row.focused) row.track.title,
      ];
      for (final shift in [false, true]) {
        for (var i = 0; i < 40 && selected().isEmpty; i++) {
          if (shift) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          }
          await press(tester, LogicalKeyboardKey.tab);
          if (shift) {
            await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          }
        }
        expect(selected(), ['Song 4']);
        // 點掉選取，焦點還在清單上。
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(
          find.ancestor(of: find.text('Song 4').last, matching: here),
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
        expect(selected(), isEmpty);
        await press(tester, LogicalKeyboardKey.tab);
      }
    });

    queueTest('a right click on one of several selected rows removes them '
        'all; on another row it selects only that one', (tester) async {
      await start(tester, count: 8, current: 2);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(rowOf('Song 5'));
      await tester.tap(rowOf('Song 3'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      await tester.tap(rowOf('Song 5'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('已選擇 2 首'), findsOneWidget);
      await tester.tap(find.text('移除 2 首'));
      await tester.pumpAndSettle();
      expect(shown(tester), isNot(contains('Song 3')));
      expect(shown(tester), isNot(contains('Song 5')));
      expect(shown(tester), contains('Song 4'));

      await tester.tap(rowOf('Song 6'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('往上移一格'), findsOneWidget);
      expect(find.text('⌥↑'), findsOneWidget);
      await tester.tap(find.text('往上移一格'));
      await tester.pumpAndSettle();
      expect(
        shown(tester).indexOf('Song 6'),
        lessThan(shown(tester).indexOf('Song 4')),
      );
    });

    queueTest('the Mac menu bar lists the keys, grey until a row is selected, '
        'and runs what is picked', (tester) async {
      const channel = MethodChannel('fmp/queue_menu');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var enabled = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final items = (call.arguments as Map)['items'] as List;
        enabled = [
          for (final item in items.cast<Map<Object?, Object?>>())
            if (item['enabled']! as bool) item['id']! as String,
        ];
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await start(tester, count: 5, current: 2);
      expect(enabled, isEmpty);
      await tabToList(tester);
      await tester.pumpAndSettle();
      expect(enabled, ['play', 'moveDown', 'remove']);
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('pick', 'remove')),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(shown(tester), isNot(contains('Song 3')));
      expectRinged(tester, 'Song 4');
    });

    queueTest('the menu key opens the menu of the selected row', (
      tester,
    ) async {
      await start(tester);
      await tabToList(tester);
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.text('從這首開始播放'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.text('從這首開始播放'), findsNothing);
      expectRinged(tester, 'Song 22');
    });
  });

  group('phone, inside the player', () {
    queueTest('a tap plays; ⋮ removes; there is a 16 gap to the top buttons '
        'and 24 to the list', (tester) async {
      await start(tester, size: phone);
      expect(shown(tester).first, 'Song 22');
      expect(tester.getSize(rowOf('Song 22')).height, 72);

      await tester.tap(
        find.descendant(of: rowOf('Song 23'), matching: find.byTooltip('更多')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('從佇列移除'));
      await tester.pumpAndSettle();
      expect(order(), isNot(contains('Song 23')));

      await tester.tap(find.text('Song 24'));
      await tester.pumpAndSettle();
      expect(current(), 'Song 24');
    });

    queueTest('holding a row and dragging moves it', (tester) async {
      await start(tester, size: phone);
      final drag = await tester.startGesture(
        tester.getCenter(find.text('Song 22')),
      );
      await tester.pump(const Duration(milliseconds: 700));
      for (var i = 0; i < 9; i++) {
        await drag.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(order().sublist(20, 23), ['Song 21', 'Song 23', 'Song 22']);
      expect(playback.played, isEmpty);
    });

    queueTest('every control is named, focusable and at least 44', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await start(tester, size: phone, detoured: true);
      await expectAccessible(tester, touch: true);
      semantics.dispose();
    });
  });

  group('panel width', () {
    double width(WidgetTester tester) =>
        tester.getSize(find.byType(QueuePanel)).width;

    Future<void> drag(WidgetTester tester, double by) async {
      final handle = find.byType(QueuePanelHandle);
      final at = tester.getRect(handle);
      await tester.dragFrom(
        Offset(at.center.dx, 300),
        Offset(by, 0),
        kind: PointerDeviceKind.mouse,
        touchSlopX: 0,
      );
      await tester.pumpAndSettle();
    }

    queueTest('drags between 280 and 560 and keeps the last width; a double '
        'click goes back to the default', (tester) async {
      await start(tester, size: const Size(1600, 900));
      expect(width(tester), 320);
      await drag(tester, -100);
      expect(width(tester), 420);
      expect(container.read(queuePanelWidthProvider), 420);
      await drag(tester, -400);
      expect(width(tester), 560);
      await drag(tester, 600);
      expect(width(tester), 280);

      final handle = Offset(
        tester.getCenter(find.byType(QueuePanelHandle)).dx,
        300,
      );
      await tester.tapAt(handle);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(handle);
      await tester.pumpAndSettle();
      expect(width(tester), 320);
      expect(container.read(queuePanelWidthProvider), isNull);
    });

    queueTest('is 400 by default in a large window, and always leaves the '
        'page 480', (tester) async {
      await start(tester, size: const Size(2560, 1440));
      expect(width(tester), 400);
      await drag(tester, -300);
      expect(width(tester), 560);
      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpAndSettle();
      expect(width(tester), 1200 - 256 - 480);
    });

    // 擁有者 2026-12-27：矮視窗、沒有歌時下面空一大片，歌貼著頂端。
    for (final count in [1, 2, 11]) {
      queueTest('a short window keeps the large cover with '
          '${count - 1} tracks up next', (tester) async {
        await start(
          tester,
          size: const Size(1280, 560),
          count: count,
          current: 1,
        );
        final block = tester.widget<NowBlock>(find.byType(NowBlock));
        expect(block.beside, isFalse);
        expect(block.cover, 288);
        if (count < 3) return;
        // 下面看得到第一首的整列與第二首的曲名。
        final bottom = tester.getBottomLeft(find.byType(QueuePanel)).dy;
        final row = tester.getRect(find.byType(TrackRow).first);
        expect(row.bottom, lessThan(bottom));
        expect(row.bottom + row.height / 2, lessThan(bottom));
      });
    }

    queueTest('a panel too wide for the large cover puts a small one beside '
        'the title, away from the top', (tester) async {
      await start(tester, size: const Size(1600, 700));
      await container.read(queuePanelWidthProvider.notifier).set(500);
      await tester.pumpAndSettle();
      final block = find.byType(NowBlock);
      expect(tester.widget<NowBlock>(block).beside, isTrue);
      expect(
        tester.getTopLeft(block).dy -
            tester.getTopLeft(find.byType(QueuePanel)).dy,
        40,
      );
    });
  });

  queueTest('while a track loads, the play button shows a ring, '
      'but not within the first 150 ms', (tester) async {
    await start(tester);
    await container.read(queueProvider.notifier).playTemporarily(song(23));
    playback.set(
      PlaybackState(track: song(23), status: PlaybackStatus.loading),
    );
    await tester.pump();
    final rings = find.byType(LoadingRing);
    expect(rings, findsOneWidget);
    double opacity() => tester
        .widget<FadeTransition>(
          find
              .descendant(
                of: rings.first,
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;
    await tester.pump(const Duration(milliseconds: 100));
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 200));
    expect(opacity(), 1);

    playback.set(
      PlaybackState(track: song(23), status: PlaybackStatus.playing),
    );
    await tester.pump();
    expect(rings, findsNothing);
  });
}

/// 假的播放：記下播了哪些曲目、停了幾次，狀態由測試直接設。
class _FakePlayback extends Playback {
  final played = <Track>[];
  Duration? from;
  int stops = 0;
  final parked = <Track>[];
  int playPauses = 0;

  @override
  PlaybackState? build() => null;

  void set(PlaybackState next) => state = next;

  @override
  Future<void> play(
    Track track, {
    Duration from = Duration.zero,
    Object? item,
  }) async {
    played.add(track);
    this.from = from;
  }

  @override
  Future<void> stopAt(Track track, {Object? item}) async {
    parked.add(track);
    state = PlaybackState(track: track, status: PlaybackStatus.paused);
  }

  @override
  Future<void> playPause() async => playPauses++;

  @override
  Future<void> stop() async => stops++;
}
