import 'package:flutter/foundation.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/smooth_progress.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/now_playing/mini_player.dart';
import 'package:fmp/ui/now_playing/transport_bar.dart';
import 'package:fmp/ui/now_playing/spine.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/toast/toast.dart';
import 'package:fmp/ui/shell/app_shell.dart';
import 'package:fmp/ui/shell/queue_panel.dart';
import 'package:fmp/ui/shell/phone_dock.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:fmp/ui/shell/side_bar.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

import '../support/a11y.dart';
import '../support/motion.dart';
import '../support/shell.dart';

import 'package:fmp/ui/shell/destination.dart';

/// 外殼的播放控制（`docs/design/DESIGN.md`〈手機〉〈桌面〉）：手機的迷你播放器、
/// 桌面與中寬度的播放膠囊，顯示目前曲目與書脊式進度，能暫停、繼續；
/// 播放失敗時跳出依錯誤分類寫的提示（brief〈錯誤、log 與診斷〉）。播放換成
/// [_FakePlayback]，狀態由測試直接設。
void main() {
  const phone = Size(390, 844);
  const tablet = Size(820, 1180);
  const desktop = Size(1280, 800);

  const track = Track(
    ref: TrackRef(pluginId: 'demo', trackId: 't1'),
    title: '晴天',
    author: '某 UP 主',
    duration: Duration(minutes: 4, seconds: 12),
  );

  late Directory logDir;
  late Log log;
  late PluginHost host;
  late _FakePlayback playback;
  late _FakeQueue queue;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    logDir = Directory.systemTemp.createTempSync('fmp_now_playing_');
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

  PlaybackState state(
    PlaybackStatus status, {
    Duration position = const Duration(minutes: 1, seconds: 36),
    AppError? error,
  }) => PlaybackState(
    track: track,
    status: status,
    position: position,
    duration: track.duration,
    error: error,
  );

  Future<void> start(
    WidgetTester tester,
    Size size, {
    PlaybackState? initial,
    Queue initialQueue = Queue.empty,
    TemporaryPlay? temporary,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    playback = _FakePlayback(initial);
    queue = _FakeQueue(initialQueue);
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          pluginHostProvider.overrideWith((_) => host),
          playbackProvider.overrideWith(() => playback),
          // 進度停在測試給的位置：用真的碼錶時，機器一忙就往前走了。
          progressStopwatchProvider.overrideWithValue(_StoppedClock.new),
          queueProvider.overrideWith(() => queue),
          temporaryPlayProvider.overrideWith(() => _FixedTemporary(temporary)),
        ],
      ),
    );
    // 不用 pumpAndSettle：播放中時首頁「繼續聽」的等化器一直在動。
    await _settle(tester);
  }

  /// 臨時播放 [track]。
  TemporaryPlay temporaryTrack() => TemporaryPlay.start([track]);

  Future<void> set(WidgetTester tester, PlaybackState next) async {
    playback.set(next);
    await tester.pumpAndSettle();
  }

  /// [next] 播不了，佇列的處理是 [outcome]（[playbackFailureProvider]）。
  Future<void> fail(
    WidgetTester tester,
    PlaybackState next,
    FailureOutcome outcome, {
    int streak = 1,
  }) async {
    playback.set(next);
    ProviderScope.containerOf(tester.element(find.byType(AppShell)))
        .read(playbackFailureProvider.notifier)
        .set(PlaybackFailure(next, outcome, streak: streak));
    await tester.pumpAndSettle();
  }

  Track other(String id) => Track(
    ref: TrackRef(pluginId: 'demo', trackId: id),
    title: id,
    author: 'B',
  );

  /// 目前那首在中間：有上一首也有下一首。
  final middle = Queue.empty.add([other('a'), track, other('b')]).jumpTo(1);

  /// 只有一首：沒有上一首、下一首。
  final single = Queue.empty.add([track]);

  final queueButton = find.byKey(const Key('queue-button'));

  /// 照 manifest 畫出來的音源標識，螢幕閱讀器讀音源名稱。
  final sourceMark = find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == 'Demo Source',
  );

  /// 書脊畫到膠囊的幾分之幾。
  double played(WidgetTester tester, Finder capsule) => tester
      .widgetList<CustomPaint>(
        find.descendant(of: capsule, matching: find.byType(CustomPaint)),
      )
      .map((paint) => paint.painter)
      .whereType<SpinePainter>()
      .single
      .at;

  /// 外殼的無障礙（`docs/design/DESIGN.md`〈無障礙〉）：開在空狀態的音樂庫，
  /// 畫面上只有外殼的控制，各種寬度一起檢查。
  group('accessibility', () {
    const ipad13 = Size(1376, 1032);

    Future<void> startShell(
      WidgetTester tester,
      Size size, {
      TargetPlatform? platform,
    }) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await start(
        tester,
        size,
        initial: state(PlaybackStatus.paused),
        initialQueue: middle,
      );
      await openDestination(tester, Destination.library);
      await tester.pumpAndSettle();
    }

    for (final (name, size, platform) in [
      ('phone', phone, null),
      ('tablet', tablet, null),
      ('13-inch iPad', ipad13, null),
      ('desktop', desktop, TargetPlatform.macOS),
      ('narrow desktop window', const Size(960, 720), TargetPlatform.macOS),
    ]) {
      testWidgets('$name: every control has a name, takes keyboard focus, and '
          'is at least 44 on touch or 28 with a mouse', (tester) async {
        final semantics = tester.ensureSemantics();
        await startShell(tester, size, platform: platform);

        await expectAccessible(tester, touch: platform == null);
        semantics.dispose();
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('phone: Tab walks the mini player, its buttons, the tabs and '
        'the search orb, one focus ring at a time', (tester) async {
      final semantics = tester.ensureSemantics();
      await startShell(tester, phone);

      final visited = await tabThrough(tester, 9);
      expect(
        visited,
        containsAllInOrder(<Matcher>[
          startsWith('晴天'),
          equals('播放'),
          equals('下一首'),
          equals('首頁'),
          equals('音樂庫'),
          equals('設定'),
          equals('搜尋'),
        ]),
      );
      semantics.dispose();
    });

    testWidgets('phone: screen readers hear that tapping the mini player '
        'opens the player, on the same node as the tap', (tester) async {
      final semantics = tester.ensureSemantics();
      await startShell(tester, phone);

      final mini = find.semantics.byLabel(RegExp('^晴天')).evaluate().single;
      final data = mini.getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(mini.hintOverrides?.onTapHint, t.player.open);
      semantics.dispose();
    });

    testWidgets('phone: the search orb is a node of its own size for screen '
        'readers, not the whole screen', (tester) async {
      final semantics = tester.ensureSemantics();
      await startShell(tester, phone);

      final orb = find.semantics.byLabel('搜尋').evaluate().single;
      expect(orb.rect.size, const Size(62, 62));
      semantics.dispose();
    });

    testWidgets('desktop: Tab walks the capsule, the sidebar and the panel, '
        'also out of a page with nothing to focus', (tester) async {
      final semantics = tester.ensureSemantics();
      await startShell(tester, desktop, platform: TargetPlatform.macOS);

      final visited = await tabThrough(tester, 16);
      for (final label in [
        '隨機', '上一首', '播放', '下一首', '循環', //
        '靜音', '佇列', '首頁', '音樂庫', '設定', '接下來', '更多',
      ]) {
        expect(visited, contains(label));
      }
      semantics.dispose();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a mouse click does not draw a focus ring', (tester) async {
      await startShell(tester, desktop, platform: TargetPlatform.macOS);

      await tester.tap(
        find.descendant(of: find.byType(SideBar), matching: find.text('首頁')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(visibleFocusRings(), 0);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('13-inch iPad: sidebar items take 44 tall while their '
        'highlight stays 32', (tester) async {
      await startShell(tester, ipad13);

      final item = find.ancestor(
        of: find.descendant(
          of: find.byType(SideBar),
          matching: find.text('首頁'),
        ),
        matching: find.byType(ShellButton),
      );
      expect(tester.getSize(item).height, 44);
      final highlight = find.descendant(
        of: item,
        matching: find.byType(AnimatedContainer),
      );
      expect(tester.getSize(highlight.first).height, 32);
    });

    testWidgets('the capsule reads its empty part as a playback position '
        'slider that steps 5 seconds', (tester) async {
      final semantics = tester.ensureSemantics();
      await startShell(tester, desktop, platform: TargetPlatform.macOS);

      final slider = find.semantics.byLabel('播放進度');
      final data = slider.evaluate().single.getSemanticsData();
      expect(data.flagsCollection.isSlider, isTrue);
      expect(data.value, '1:36');
      expect(data.increasedValue, '1:41');
      tester.semantics.performAction(slider, SemanticsAction.increase);
      expect(playback.seeks, [const Duration(minutes: 1, seconds: 41)]);
      semantics.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('phone mini player', () {
    testWidgets('is not there without a current track', (tester) async {
      await start(tester, phone);
      expect(find.byType(MiniPlayer), findsNothing);
      expect(
        find.descendant(of: find.byType(PhoneDock), matching: find.text('首頁')),
        findsOneWidget,
      );
    });

    testWidgets('shows the track, its source mark and the time', (
      tester,
    ) async {
      await start(tester, phone, initial: state(PlaybackStatus.playing));

      final mini = find.byType(MiniPlayer);
      Finder inMini(Finder f) => find.descendant(of: mini, matching: f);
      expect(inMini(find.text('晴天')), findsOneWidget);
      expect(inMini(find.text('某 UP 主')), findsOneWidget);
      expect(inMini(find.text('· 1:36 / 4:12')), findsOneWidget);
      expect(inMini(sourceMark), findsOneWidget);
    });

    testWidgets('is one node for screen readers, apart from the page', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await start(tester, phone, initial: state(PlaybackStatus.playing));

      expect(
        find.descendant(
          of: find.byType(MiniPlayer),
          matching: find.bySemanticsLabel(
            RegExp('晴天\nDemo Source\n某 UP 主\n· 1:36 / 4:12'),
          ),
        ),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('pauses and resumes', (tester) async {
      await start(tester, phone, initial: state(PlaybackStatus.playing));

      await tester.tap(find.byTooltip('暫停'));
      expect(playback.playPauses, 1);
      await set(tester, state(PlaybackStatus.paused));
      expect(find.byTooltip('暫停'), findsNothing);
      await tester.tap(find.byTooltip('播放'));
      expect(playback.playPauses, 2);
    });

    testWidgets('skips to the next track', (tester) async {
      await start(
        tester,
        phone,
        initial: state(PlaybackStatus.playing),
        initialQueue: middle,
      );

      await tester.tap(find.byTooltip('下一首'));
      expect(queue.calls, ['next']);
      expect(find.byTooltip('上一首'), findsNothing);
    });

    testWidgets('the next button is disabled on the last track', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        initial: state(PlaybackStatus.playing),
        initialQueue: single,
      );

      await tester.tap(find.byTooltip('下一首'), warnIfMissed: false);
      expect(queue.calls, isEmpty);
    });

    testWidgets('a temporary track looks like any other, and next goes '
        'back to the queue even from its last track', (tester) async {
      await start(
        tester,
        phone,
        initial: state(PlaybackStatus.playing),
        initialQueue: single,
        temporary: temporaryTrack(),
      );

      expect(find.text('臨時'), findsNothing);
      await tester.tap(find.byTooltip('下一首'));
      expect(queue.calls, ['next']);
    });

    testWidgets('with nothing in the queue to go back to, next is disabled', (
      tester,
    ) async {
      await start(
        tester,
        phone,
        initial: state(PlaybackStatus.playing),
        temporary: temporaryTrack(),
      );

      await tester.tap(find.byTooltip('下一首'), warnIfMissed: false);
      expect(queue.calls, isEmpty);
    });

    testWidgets('the spine follows the position', (tester) async {
      await start(
        tester,
        phone,
        initial: state(PlaybackStatus.playing, position: Duration.zero),
      );
      final mini = find.byType(MiniPlayer);
      expect(played(tester, mini), closeTo(0, .001));

      await set(
        tester,
        state(PlaybackStatus.playing, position: const Duration(seconds: 63)),
      );
      // 進度停在整數個像素上：最多差一個像素（這裡的膠囊約 360 像素寬）。
      expect(played(tester, mini), closeTo(.25, .003));

      await set(
        tester,
        state(PlaybackStatus.playing, position: track.duration!),
      );
      expect(played(tester, mini), closeTo(1, .001));
    });
  });

  group('transport', () {
    for (final (name, size) in [('desktop', desktop), ('tablet', tablet)]) {
      testWidgets('$name: is not there without a current track', (
        tester,
      ) async {
        await start(tester, size);
        expect(find.byType(TransportBar), findsNothing);
      });

      testWidgets('$name: shows the track and pauses, and its spine follows '
          'the position', (tester) async {
        // 測試的字型比真的寬：桌面給寬一點的視窗，時間才放得下。
        await start(
          tester,
          size == desktop ? const Size(1600, 900) : size,
          initial: state(PlaybackStatus.playing),
        );

        final bar = find.byType(TransportBar);
        Finder inBar(Finder f) => find.descendant(of: bar, matching: f);
        expect(inBar(find.text('晴天')), findsOneWidget);
        expect(inBar(find.text('某 UP 主')), findsOneWidget);
        expect(inBar(find.text('1:36 / 4:12')), findsOneWidget);
        expect(inBar(sourceMark), findsOneWidget);
        expect(played(tester, bar), closeTo(96 / 252, .001));

        await tester.tap(inBar(find.byTooltip('暫停')));
        expect(playback.playPauses, 1);
      });

      testWidgets('$name: skips back and forward', (tester) async {
        await start(
          tester,
          size,
          initial: state(PlaybackStatus.playing),
          initialQueue: middle,
        );

        await tester.tap(find.byTooltip('上一首'));
        await tester.tap(find.byTooltip('下一首'));
        expect(queue.calls, ['previous', 'next']);
      });

      testWidgets('$name: during temporary play both skips go back to the '
          'queue', (tester) async {
        await start(
          tester,
          size,
          initial: state(PlaybackStatus.playing),
          initialQueue: single,
          temporary: temporaryTrack(),
        );

        expect(find.text('臨時'), findsNothing);
        await tester.tap(find.byTooltip('上一首'));
        await tester.tap(find.byTooltip('下一首'));
        expect(queue.calls, ['previous', 'next']);
      });

      testWidgets('$name: skipping is disabled at the ends', (tester) async {
        await start(
          tester,
          size,
          initial: state(PlaybackStatus.playing),
          initialQueue: single,
        );

        await tester.tap(find.byTooltip('上一首'), warnIfMissed: false);
        await tester.tap(find.byTooltip('下一首'), warnIfMissed: false);
        expect(queue.calls, isEmpty);
      });
    }

    testWidgets('is one node for screen readers, apart from the page', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await start(tester, desktop, initial: state(PlaybackStatus.playing));

      expect(
        find.descendant(
          of: find.byType(TransportBar),
          matching: find.bySemanticsLabel(RegExp('^晴天\nDemo Source\n某 UP 主')),
        ),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testWidgets('a narrow window drops the time', (tester) async {
      await start(
        tester,
        const Size(720, 560),
        initial: state(PlaybackStatus.playing),
      );
      expect(find.text('1:36 / 4:12'), findsNothing);
      expect(find.text('晴天'), findsOneWidget);
    });
  });

  /// 中寬度叫出詳情面板時膠囊讓到面板左邊，可能只剩 264 寬：曲名還在，
  /// 按鈕不溢位，過場的途中也是。
  group('the capsule beside the floating panel', () {
    final title = find.descendant(
      of: find.byType(TransportBar),
      matching: find.text('晴天'),
    );

    for (final (width, modes) in [
      (720.0, false),
      (800.0, false),
      (900.0, true),
    ]) {
      testWidgets('at ${width.toInt()} wide it keeps the title', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        await start(
          tester,
          Size(width, 600),
          initial: state(PlaybackStatus.paused),
          initialQueue: middle,
        );
        final shuffle = find.descendant(
          of: find.byType(TransportBar),
          matching: find.byTooltip('隨機'),
        );
        expect(shuffle, findsOneWidget);
        final closed = tester.getRect(shuffle);

        // 溢位在測試裡會丟例外，所以每一幀都查到了。
        var halfway = false;
        await tester.tap(queueButton);
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (shuffle.evaluate().isNotEmpty) {
            final shown = tester
                .widget<Opacity>(
                  find
                      .ancestor(of: shuffle, matching: find.byType(Opacity))
                      .first,
                )
                .opacity;
            halfway |= shown > 0 && shown < 1;
          }
        }
        // 測試的字型一個字和字級一樣寬。
        expect(tester.getSize(title).width, 2 * 13);
        expect(shuffle, modes ? findsOneWidget : findsNothing);
        expect(halfway, !modes);
        final bar = tester.getRect(find.byType(TransportBar));
        for (final name in [if (modes) '上一首', '播放', '下一首']) {
          final button = tester.getRect(
            find.descendant(
              of: find.byType(TransportBar),
              matching: find.byTooltip(name),
            ),
          );
          expect(bar.expandToInclude(button), bar, reason: name);
          expect(button.left, greaterThan(tester.getRect(title).right));
        }

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(tester.getRect(shuffle), closed);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });

  /// 膠囊在各種視窗寬度、面板開著關著與過場的途中都放得下，曲名看得到。
  /// 中寬度開著面板時膠囊可以窄到 136（平板 96）。
  group('the capsule at every width', () {
    const long = Track(
      ref: TrackRef(pluginId: 'demo', trackId: 'long'),
      title: '這是一首名字非常非常長的歌曲完整版官方高畫質音訊收藏紀念版',
      author: '一個名字也很長很長的 UP 主頻道官方帳號',
      duration: Duration(hours: 12, minutes: 34, seconds: 56),
    );
    final widths = [for (var w = 560.0; w <= 1300; w += 10) w, 599.0, 1199.0]
      ..sort();

    for (final (name, platform) in [
      ('desktop', TargetPlatform.macOS),
      ('tablet', TargetPlatform.android),
    ]) {
      testWidgets('$name: nothing overflows and the title shows', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        await start(
          tester,
          const Size(1280, 800),
          initial: PlaybackState(
            track: long,
            status: PlaybackStatus.paused,
            position: const Duration(hours: 10),
            duration: long.duration,
          ),
          initialQueue: middle,
        );
        final bar = find.byType(TransportBar);
        Finder inBar(Finder f) => find.descendant(of: bar, matching: f);
        final title = inBar(find.text(long.title));

        // 同一個排版物件的溢出框架只回報一次，所以每一幀自己看。每個寬度
        // 只記第一次。
        final overflowing = <double, String>{};
        final hidden = <double, String>{};
        var at = '';
        final report = FlutterError.onError;
        FlutterError.onError = (_) {};
        void check(double width) {
          if (bar.evaluate().isEmpty) return;
          final box = tester.getRect(bar);
          final text = tester.getRect(title);
          final play = inBar(find.byTooltip('播放'));
          // 面板旁邊最窄的平板膠囊只剩曲名。
          final right = play.evaluate().isEmpty
              ? box.right
              : tester.getRect(play).left;
          final whole =
              inBar(find.byType(Cover)).evaluate().isNotEmpty &&
              play.evaluate().isNotEmpty &&
              inBar(find.byTooltip('下一首')).evaluate().isNotEmpty;
          // 760 以上什麼都不少；桌面任何寬度都能暫停。
          if (width >= 760 && !whole ||
              platform == TargetPlatform.macOS && play.evaluate().isEmpty) {
            hidden.putIfAbsent(width, () => '$at: capsule ${box.width}, gone');
          }
          for (final flex in tester.renderObjectList(
            inBar(find.byWidgetPredicate((w) => w is Flex)),
          )) {
            if (flex.toStringShort().contains('OVERFLOWING')) {
              overflowing.putIfAbsent(
                width,
                () => '$at: capsule ${box.width}, a row overflows',
              );
            }
          }
          // 兩個字：測試的字型一個字和字級一樣寬。
          if (text.width < (platform == TargetPlatform.macOS ? 26 : 30) ||
              text.left < box.left ||
              text.right > right ||
              right > box.right) {
            hidden.putIfAbsent(
              width,
              () => '$at: capsule ${box.width}, title ${text.width}',
            );
          }
        }

        Future<void> frames(double width, String phase) async {
          for (var i = 0; i < 45; i++) {
            at = '${width.toInt()} $phase frame $i';
            await tester.pump(const Duration(milliseconds: 16));
            check(width);
          }
        }

        try {
          for (final width in widths) {
            tester.view.physicalSize = Size(width, 800);
            await frames(width, 'resized');
            if (width < 600) continue;
            // 寬級的面板本來就開著：按一次關、再按一次開。中寬度是開、關。
            for (final step in ['toggle', 'toggle back']) {
              if (queueButton.evaluate().isNotEmpty) {
                await tester.tap(queueButton);
              } else {
                await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              }
              await frames(width, step);
            }
          }
        } finally {
          FlutterError.onError = report;
          debugDefaultTargetPlatformOverride = null;
        }
        expect([...overflowing.values, ...hidden.values].join('\n'), isEmpty);
      });
    }
  });

  /// 詳情面板叫出與收起（`docs/design/DESIGN.md` §3.4 的 morph）：中寬度從
  /// 右邊滑入並淡入，寬版面板寬度跟著動、內容欄與播放膠囊一起讓；減少動態
  /// 效果時只淡入淡出。
  group('detail panel motion', () {
    const medium = Size(960, 720);
    const halfway = Duration(milliseconds: 260);

    Finder motion() => find.byKey(const Key('queue-panel-motion'));
    Rect panel(WidgetTester tester) => tester.getRect(find.byType(QueuePanel));
    double opacity(WidgetTester tester) =>
        tester.widget<Opacity>(motion()).opacity;
    double capsuleRight(WidgetTester tester) =>
        tester.getRect(find.byType(TransportBar)).right;

    Future<void> desktopStart(WidgetTester tester, Size size) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await start(tester, size, initial: state(PlaybackStatus.paused));
    }

    Future<void> tapHalfway(WidgetTester tester) async {
      await tester.tap(queueButton);
      await tester.pump();
      await tester.pump(halfway);
    }

    /// 浮動面板開著時膠囊很窄、佇列鈕收掉了：用 Esc 關。
    Future<void> escapeHalfway(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(halfway);
    }

    // 中寬度浮動面板：右邊離視窗 8，寬 320；播放膠囊右端讓到面板左邊 24。
    const openLeft = 960 - 8 - 320.0;
    const capsuleOpen = openLeft - 24;
    const capsuleClosed = 960 - 24.0;

    testWidgets('medium: the floating panel slides in from the right and '
        'fades in, the capsule giving way along with it; hiding reverses it', (
      tester,
    ) async {
      await desktopStart(tester, medium);
      await tapHalfway(tester);
      expect(panel(tester).left, inExclusiveRange(openLeft, 960));
      expect(opacity(tester), inExclusiveRange(0, 1));
      expect(
        capsuleRight(tester),
        inExclusiveRange(capsuleOpen, capsuleClosed),
      );

      await _settle(tester);
      expect(panel(tester).left, openLeft);
      expect(opacity(tester), 1);
      expect(capsuleRight(tester), capsuleOpen);

      await escapeHalfway(tester);
      expect(panel(tester).left, inExclusiveRange(openLeft, 960));
      expect(opacity(tester), inExclusiveRange(0, 1));
      expect(
        capsuleRight(tester),
        inExclusiveRange(capsuleOpen, capsuleClosed),
      );

      await _settle(tester);
      expect(find.byType(QueuePanel), findsNothing);
      expect(capsuleRight(tester), capsuleClosed);
      debugDefaultTargetPlatformOverride = null;
    });

    // 寬版常駐面板：寬 320 貼右；內容欄（macOS 上包在拖動區的閘裡）右緣是
    // 面板左緣，播放膠囊離它 24。
    const wideOpenLeft = 1280 - 320.0;
    double contentRight(WidgetTester tester) =>
        tester.getRect(find.byType(ShellTopStripGate)).right;

    testWidgets('wide: hiding the docked panel narrows it away while the '
        'content and the capsule widen with it; showing reverses it', (
      tester,
    ) async {
      await desktopStart(tester, desktop);
      expect(panel(tester).left, wideOpenLeft);
      expect(contentRight(tester), wideOpenLeft);
      expect(capsuleRight(tester), wideOpenLeft - 24);

      await tapHalfway(tester);
      expect(panel(tester).left, inExclusiveRange(wideOpenLeft, 1280));
      expect(contentRight(tester), panel(tester).left);
      expect(
        capsuleRight(tester),
        inExclusiveRange(wideOpenLeft - 24, 1280 - 24),
      );

      await _settle(tester);
      expect(find.byType(QueuePanel), findsNothing);
      expect(contentRight(tester), 1280);
      expect(capsuleRight(tester), 1280 - 24);

      await tapHalfway(tester);
      expect(panel(tester).left, inExclusiveRange(wideOpenLeft, 1280));
      expect(contentRight(tester), panel(tester).left);

      await _settle(tester);
      expect(panel(tester).left, wideOpenLeft);
      expect(contentRight(tester), wideOpenLeft);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('switching to settings, which starts collapsed, does not '
        'animate the panel', (tester) async {
      await desktopStart(tester, desktop);
      await tester.tap(
        find.descendant(of: find.byType(SideBar), matching: find.text('設定')),
      );
      await tester.pump();
      await tester.pump(halfway);
      expect(find.byType(QueuePanel), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('with reduced motion the panel only fades, in both layouts', (
      tester,
    ) async {
      reduceMotion(tester);
      await desktopStart(tester, medium);
      await tapHalfway(tester);
      expect(panel(tester).left, openLeft);
      expect(opacity(tester), inExclusiveRange(0, 1));
      await _settle(tester);
      await escapeHalfway(tester);
      expect(panel(tester).left, openLeft);
      expect(opacity(tester), inExclusiveRange(0, 1));
      await _settle(tester);
      expect(find.byType(QueuePanel), findsNothing);

      await desktopStart(tester, desktop);
      await tapHalfway(tester);
      expect(panel(tester).left, wideOpenLeft);
      expect(opacity(tester), inExclusiveRange(0, 1));
      await _settle(tester);
      expect(find.byType(QueuePanel), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  /// 小元件出現（`docs/design/DESIGN.md`〈狀態變化對照〉）：out 280 淡入並
  /// 從下面滑上來不超過 20；減少動態效果時只淡入，照樣 280。
  group('appearing', () {
    const halfway = Duration(milliseconds: 100);

    double opacityAbove(WidgetTester tester, Finder finder) => tester
        .widgetList<FadeTransition>(
          find.ancestor(of: finder, matching: find.byType(FadeTransition)),
        )
        .fold(1.0, (value, fade) => value * fade.opacity.value);

    /// 出現到一半時 [finder] 的位置比到位時低多少、透明度多少。
    Future<({double drop, double opacity})> halfwayIn(
      WidgetTester tester,
      Finder finder,
      Future<void> Function() show,
    ) async {
      await show();
      await tester.pump();
      await tester.pump(halfway);
      final top = tester.getRect(finder).top;
      final opacity = opacityAbove(tester, finder);
      await _settle(tester);
      return (drop: top - tester.getRect(finder).top, opacity: opacity);
    }

    for (final (name, size, widget) in [
      ('phone mini player', phone, MiniPlayer),
      ('medium capsule', const Size(960, 720), TransportBar),
      ('desktop capsule', desktop, TransportBar),
    ]) {
      testWidgets('$name: fades in rising from below when a track starts', (
        tester,
      ) async {
        await start(tester, size);
        final at = await halfwayIn(
          tester,
          find.byType(widget),
          () async => playback.set(state(PlaybackStatus.playing)),
        );
        expect(at.opacity, inExclusiveRange(0, 1));
        expect(at.drop, inExclusiveRange(0, 20));
      });

      testWidgets('$name: with reduced motion only fades in, over its full '
          'duration', (tester) async {
        reduceMotion(tester);
        await start(tester, size);
        final at = await halfwayIn(
          tester,
          find.byType(widget),
          () async => playback.set(state(PlaybackStatus.playing)),
        );
        expect(at.opacity, inExclusiveRange(0, 1));
        expect(at.drop, 0);
      });
    }

    for (final reduced in [false, true]) {
      testWidgets(
        'toast: fades in${reduced ? ' without moving, with reduced '
                  'motion' : ' rising from below'}',
        (tester) async {
          if (reduced) reduceMotion(tester);
          await start(tester, phone, initial: state(PlaybackStatus.playing));
          final message = find.textContaining('找不到「晴天」');
          final at = await halfwayIn(tester, message, () async {
            playback.set(state(PlaybackStatus.failed, error: const NotFound()));
            ProviderScope.containerOf(tester.element(find.byType(AppShell)))
                .read(playbackFailureProvider.notifier)
                .set(
                  PlaybackFailure(
                    state(PlaybackStatus.failed, error: const NotFound()),
                    FailureOutcome.skipped,
                    streak: 1,
                  ),
                );
          });
          expect(at.opacity, inExclusiveRange(0, 1));
          expect(at.drop, reduced ? 0 : inExclusiveRange(0, 20));
        },
      );
    }
  });

  group('toast', () {
    for (final (name, size) in [('phone', phone), ('desktop', desktop)]) {
      testWidgets('$name: a track it cannot connect to says so and '
          'offers a retry', (tester) async {
        await start(tester, size, initial: state(PlaybackStatus.playing));

        await fail(
          tester,
          state(PlaybackStatus.failed, error: const NetworkError()),
          FailureOutcome.stayed,
        );
        expect(find.text('連不上「晴天」的音源，無法播放。'), findsOneWidget);
        await tester.tap(find.text('重試'));
        await tester.pumpAndSettle();
        expect(playback.retried, [track]);
        expect(find.text('重試'), findsNothing);
      });
    }

    for (final (name, size) in [('phone', phone), ('desktop', desktop)]) {
      testWidgets('$name: waiting for the network says so once, spins, and is '
          'gone when it plays on', (tester) async {
        await start(tester, size, initial: state(PlaybackStatus.playing));
        final text = find.text('沒有網路，恢復後會接著播。');

        playback.set(state(PlaybackStatus.waitingForNetwork));
        await _settle(tester);
        expect(text, findsOneWidget);
        expect(find.byType(LoadingRing), findsWidgets);
        // 一直留著，不重複出現。
        await tester.pump(const Duration(minutes: 5));
        expect(text, findsOneWidget);

        playback.set(state(PlaybackStatus.playing));
        await _settle(tester);
        expect(text, findsNothing);
      });
    }

    testWidgets('playing on does not take away another toast', (tester) async {
      await start(tester, phone, initial: state(PlaybackStatus.playing));
      playback.set(state(PlaybackStatus.waitingForNetwork));
      await _settle(tester);
      ProviderScope.containerOf(tester.element(find.byType(AppShell)))
          .read(toastProvider.notifier)
          .show(const ToastMessage('已加入佇列'));
      await _settle(tester);
      playback.set(state(PlaybackStatus.playing));
      await _settle(tester);
      expect(find.text('已加入佇列'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('goes away by itself', (tester) async {
      await start(tester, phone, initial: state(PlaybackStatus.playing));
      await fail(
        tester,
        state(PlaybackStatus.failed, error: const NotFound()),
        FailureOutcome.skipped,
      );
      expect(find.text('找不到「晴天」，可能已被刪除。已跳下一首。'), findsOneWidget);

      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.textContaining('找不到「晴天」'), findsNothing);
    });

    for (final (name, size) in [
      ('phone', phone),
      ('desktop', desktop),
      ('medium', const Size(960, 720)),
    ]) {
      testWidgets('$name: stopping after three failures says so; 看佇列 shows '
          'the queue', (tester) async {
        await start(tester, size, initial: state(PlaybackStatus.playing));

        await fail(
          tester,
          state(PlaybackStatus.failed, error: const NotFound()),
          FailureOutcome.stopped,
          streak: 3,
        );
        expect(find.text('連續 3 首都無法播放，已停止。找不到「晴天」，可能已被刪除。'), findsOneWidget);
        await tester.tap(find.text('看佇列'));
        await tester.pumpAndSettle();
        expect(find.byType(UpNext).hitTestable(), findsOneWidget);
        expect(
          find.byType(PlayerPage),
          size == phone ? findsOneWidget : findsNothing,
        );
      });
    }
  });
}

/// 狀態由測試設定的播放；記下按了幾次播放鈕、要求播了哪些曲目、跳到哪裡。
class _FakePlayback extends Playback {
  _FakePlayback(this._initial);

  final PlaybackState? _initial;
  int playPauses = 0;
  final played = <Track>[];
  final retried = <Track>[];
  final seeks = <Duration>[];

  @override
  PlaybackState? build() => _initial;

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  void set(PlaybackState next) => state = next;

  @override
  Future<void> playPause() async => playPauses++;

  @override
  Future<void> play(
    Track track, {
    Duration from = Duration.zero,
    Object? item,
  }) async => played.add(track);

  @override
  Future<void> retry(PlaybackState failed) async => retried.add(failed.track);
}

/// 佇列由測試給定；記下按了上一首、下一首。
class _FakeQueue extends QueueController {
  _FakeQueue(this._initial);

  final Queue _initial;
  final calls = <String>[];

  @override
  Queue build() => _initial;

  @override
  Future<void> next() async => calls.add('next');

  @override
  Future<void> previous() async => calls.add('previous');
}

/// 臨時播放由測試給定。
class _FixedTemporary extends TemporaryPlayHolder {
  _FixedTemporary(this._initial);

  final TemporaryPlay? _initial;

  @override
  TemporaryPlay? build() => _initial;
}

/// 等畫面上的過場跑完（1 秒）；不等一直在動的等化器。
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// 開了也不走的碼錶。
class _StoppedClock extends Stopwatch {
  @override
  void start() {}
}
