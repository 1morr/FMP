import 'dart:async';
import 'dart:math' as math;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/traffic_lights.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/format.dart';
import 'package:fmp/ui/player/ambient_colors.dart';
import 'package:fmp/ui/player/player_background.dart';
import 'package:fmp/ui/player/player_controls.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/player/player_transition.dart';
import 'package:fmp/ui/queue/now_block.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fmp/ui/now_playing/transport_bar.dart';
import 'package:fmp/ui/shell/app_shell.dart';
import 'package:fmp/ui/shell/queue_panel.dart';
import 'package:fmp/ui/toast/toast.dart';

import '../support/motion.dart' as motion;

/// 全螢幕播放頁（票 16，`docs/design/player.html`）：從迷你播放器或播放膠囊
/// 打開，進度、控制、播放來源、佇列、⋮、安全區、紅綠燈與無障礙。播放與佇列
/// 換成記下呼叫的假的，不聯網（曲目沒有封面網址）。
///
/// 背景色場與等化器一直在動，所以不用 `pumpAndSettle`，改成一段一段 `pump`。
void main() {
  const phone = Size(390, 844);
  const desktop = Size(1280, 800);

  late Directory logDir;
  late Log log;
  late PluginHost host;
  late _FakePlayback playback;
  late _FakeQueue queue;
  late List<MethodCall> windowCalls;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    logDir = Directory.systemTemp.createTempSync('fmp_player_page_');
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

  /// 封面載入器被要過的網址。
  final requestedCovers = <String>[];

  /// 第 [n] 首（從 1 數）：四分零九秒，有網址。[covers] 時有縮圖與大封面。
  Track song(int n, {bool url = true, bool covers = false}) => Track(
    ref: TrackRef(pluginId: 'demo', trackId: 's$n'),
    title: 'Song $n',
    author: 'Artist $n',
    duration: const Duration(minutes: 4, seconds: 9),
    url: url ? 'https://example.com/v/$n' : null,
    coverUrl: covers ? 'https://example.com/c/$n/small' : null,
    coverLargeUrl: covers ? 'https://example.com/c/$n/large' : null,
  );

  /// 照稿：64 首、正在播第 6 首、不循環。
  Queue queueOf({int current = 6, int count = 64}) => Queue.empty
      .add([for (var i = 1; i <= count; i++) song(i)])
      .jumpTo(current - 1);

  PlaybackState playing(Track track) => PlaybackState(
    track: track,
    status: PlaybackStatus.playing,
    position: const Duration(minutes: 1, seconds: 36),
    duration: track.duration,
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// [finder] 外面所有淡入淡出相乘的透明度。
  double opacityAbove(WidgetTester tester, Finder finder) => tester
      .widgetList<FadeTransition>(
        find.ancestor(of: finder, matching: find.byType(FadeTransition)),
      )
      .fold(1.0, (value, fade) => value * fade.opacity.value);

  /// 在 [platform]、[size] 的視窗裡打開 App（首頁、有目前曲目），跑 [body]。
  /// 平台要在測試結束前設回去，不然框架的檢查會擋。
  void playerTest(
    String name,
    Future<void> Function(WidgetTester tester) body, {
    Size size = phone,
    TargetPlatform platform = TargetPlatform.iOS,
    bool reduceMotion = false,
    Queue? initialQueue,
    PlaybackState? initial,
    TemporaryPlay? temporary,
    EdgeInsets padding = EdgeInsets.zero,
    bool semantics = false,
    ThemeMode theme = ThemeMode.dark,
    List<Oklch>? cover,
    ImageProvider Function(String url)? covers,
  }) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      final handle = semantics ? tester.ensureSemantics() : null;
      try {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1
          ..padding = FakeViewPadding(top: padding.top, bottom: padding.bottom)
          ..viewPadding = FakeViewPadding(
            top: padding.top,
            bottom: padding.bottom,
          );
        addTearDown(tester.view.reset);
        if (reduceMotion) {
          motion.reduceMotion(tester);
        }
        windowCalls = [];
        const channel = MethodChannel('fmp/window');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              windowCalls.add(call);
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        requestedCovers.clear();
        final q = initialQueue ?? queueOf();
        playback = _FakePlayback(initial ?? playing(q.current!.track));
        queue = _FakeQueue(q);
        await tester.pumpWidget(
          buildRoot(
            overrides: [
              pluginHostProvider.overrideWith((_) => host),
              if (cover != null)
                coverColorsProvider.overrideWith((_, _) async => cover),
              playbackProvider.overrideWith(() => playback),
              queueProvider.overrideWith(() => queue),
              temporaryPlayProvider.overrideWith(
                () => _FixedTemporary(temporary),
              ),
              coverImageLoaderProvider.overrideWithValue((url) {
                requestedCovers.add(url);
                return covers?.call(url) ?? MemoryImage(_transparentPng);
              }),
            ],
          ),
        );
        ProviderScope.containerOf(tester.element(find.byType(AppShell)))
            .read(themeModeProvider.notifier)
            .set(theme);
        await settle(tester);
        await body(tester);
      } finally {
        handle?.dispose();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  /// 玻璃圓鈕 [button] 自己的語意節點（外面包著滑鼠提示，要從裡面找）。
  SemanticsNode semanticsIn(WidgetTester tester, Finder button) =>
      tester.getSemantics(
        find.descendant(of: button, matching: find.byType(FmpIcon)),
      );

  final queueInPlayer = find.descendant(
    of: find.byType(PlayerPage),
    matching: find.byType(UpNext),
  );

  /// 手機從迷你播放器、桌面從播放膠囊打開播放頁。
  Future<void> openPlayer(WidgetTester tester, {bool desktop = false}) async {
    await tester.tap(
      find.byKey(Key(desktop ? 'transport-open' : 'mini-player')),
    );
    await settle(tester);
    expect(find.byType(PlayerPage), findsOneWidget);
  }

  Future<void> closeByButton(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('player-collapse')));
    await settle(tester);
  }

  /// 打開途中播放頁露出來的那一塊；減少動態效果時沒有（null）。
  RRect? revealClip(WidgetTester tester) {
    final clip = find.byKey(const Key('player-reveal'));
    if (clip.evaluate().isEmpty) return null;
    return tester
        .widget<ClipRRect>(clip)
        .clipper!
        .getClip(tester.getSize(clip));
  }

  /// 條在畫面上的範圍（點擊區）。
  Rect barRect(WidgetTester tester) => tester.getRect(
    find.descendant(
      of: find.byType(PlayerProgress),
      matching: find.byType(GestureDetector),
    ),
  );

  /// 提示的玻璃和字都跟著主題的深淺。
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    playerTest(
      'a toast on the player has at least 4.5 contrast in the '
      '${mode.name} theme',
      (tester) async {
        final container = ProviderScope.containerOf(
          tester.element(find.byType(AppShell)),
        );
        container.read(themeModeProvider.notifier).set(mode);
        await openPlayer(tester, desktop: true);
        container
            .read(toastProvider.notifier)
            .show(ToastMessage('播不了這首', action: ToastAction('重試', () {})));
        await settle(tester);

        for (final text in ['播不了這首', '重試']) {
          expect(
            await contrastIn(tester, find.text(text)),
            greaterThanOrEqualTo(4.5),
            reason: text,
          );
        }
        await tester.pump(const Duration(seconds: 10));
      },
      size: desktop,
      platform: TargetPlatform.macOS,
    );
  }

  group('opening and closing', () {
    for (final (name, size, platform, capsule) in [
      ('phone', phone, TargetPlatform.iOS, 'mini-player'),
      ('desktop', desktop, TargetPlatform.macOS, 'transport-open'),
    ]) {
      playerTest(
        '$name: the page grows out of the playback capsule in 460 ms and '
        'shrinks back into it in 380 ms',
        (tester) async {
          final from = PlayerCapsule.rect!;
          expect(
            from.contains(tester.getCenter(find.byKey(Key(capsule)))),
            isTrue,
          );
          await tester.tap(find.byKey(Key(capsule)));
          await tester.pump();
          await tester.pump();
          expect(revealClip(tester)!.outerRect, from);
          await tester.pump(const Duration(milliseconds: 100));
          final midway = revealClip(tester)!.outerRect;
          expect(midway.width, inExclusiveRange(from.width, size.width));
          expect(midway.height, inExclusiveRange(from.height, size.height));
          await tester.pump(const Duration(milliseconds: 370));
          expect(revealClip(tester)!.outerRect, Offset.zero & size);

          await tester.tap(find.byKey(const Key('player-collapse')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 60));
          final closing = revealClip(tester)!.outerRect;
          expect(closing.width, inExclusiveRange(from.width, size.width));
          await tester.pump(const Duration(milliseconds: 330));
          await tester.pump();
          expect(find.byType(PlayerPage), findsNothing);
        },
        size: size,
        platform: platform,
      );
    }

    /// 封面是純紅的，畫面上每一格都數得到一整塊紅色：飛到一半不能露出底色，
    /// 兩端交接時也不能有一格兩邊都不在。
    for (final (name, size, platform, capsule) in [
      ('phone', phone, TargetPlatform.iOS, 'mini-player'),
      ('desktop', const Size(800, 600), TargetPlatform.macOS, 'transport-open'),
    ]) {
      for (final loaded in [true, false]) {
        playerTest(
          '$name: the cover is on screen in every frame while the page opens '
          'and closes, with the large one ${loaded ? 'loaded' : 'still loading'}',
          (tester) async {
            Future<void> frames(String key, int count) async {
              await tester.tap(find.byKey(Key(key)));
              for (var i = 0; i < count; i++) {
                await tester.pump(const Duration(milliseconds: 16));
                expect(
                  await redPixels(tester),
                  greaterThan(1100),
                  reason: '$key, frame $i',
                );
              }
            }

            for (var i = 0; i < 5; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)),
              );
              await tester.pump(const Duration(milliseconds: 100));
            }
            expect(await redPixels(tester), greaterThan(1100));
            await frames(capsule, 36);
            expect(find.byType(PlayerPage), findsOneWidget);
            await frames('player-collapse', 32);
            await settle(tester);
            expect(find.byType(PlayerPage), findsNothing);
          },
          size: size,
          platform: platform,
          initial: playing(song(6, covers: true)),
          cover: neutralCover,
          covers: (url) => !loaded && url.endsWith('/large')
              ? _NeverLoads()
              : MemoryImage(_redPng),
        );
      }
    }

    playerTest('phone: the mini player opens the player on the cover pane, '
        'the collapse button closes it', (tester) async {
      final semantics = tester.ensureSemantics();
      await openPlayer(tester);

      // 打開在封面：封面那頁在畫面上、佇列那頁沒有。
      expect(find.byType(PlayerCover), findsOneWidget);
      expect(find.byType(UpNext), findsNothing);
      expect(
        tester.getSemantics(find.byKey(const Key('player-dot-cover'))),
        isSemantics(label: '畫面：封面，第 2 頁，共 2 頁', isSelected: true),
      );
      expect(
        tester.getSemantics(find.byKey(const Key('player-dot-queue'))),
        isSemantics(isSelected: false),
      );

      await closeByButton(tester);
      expect(find.byType(PlayerPage), findsNothing);
      semantics.dispose();
    });

    playerTest(
      'desktop: the capsule opens the player, Esc closes it',
      (tester) async {
        await openPlayer(tester, desktop: true);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
        expect(find.byType(PlayerPage), findsNothing);
        expect(find.byKey(const Key('transport-open')), findsOneWidget);
      },
      size: desktop,
      platform: TargetPlatform.macOS,
    );

    playerTest('the player closes when playback ends while it is open', (
      tester,
    ) async {
      await openPlayer(tester);

      playback.clear();
      await settle(tester);

      expect(find.byType(PlayerPage), findsNothing);
    });
  });

  group('progress', () {
    playerTest('tapping the bar seeks to that fraction of the duration', (
      tester,
    ) async {
      await openPlayer(tester);

      final bar = barRect(tester);
      await tester.tapAt(Offset(bar.left + bar.width * .25, bar.top + 22));
      await tester.pump();

      expect(playback.seeks, [const Duration(microseconds: 62250000)]);
    });

    playerTest('dragging shows the time under the finger and seeks once, on '
        'release', (tester) async {
      await openPlayer(tester);
      expect(find.text('1:36'), findsOneWidget);

      final bar = barRect(tester);
      final gesture = await tester.startGesture(
        Offset(bar.left + bar.width * .25, bar.top + 22),
      );
      await gesture.moveBy(Offset(bar.width * .125, 0));
      await gesture.moveBy(Offset(bar.width * .125, 0));
      await tester.pump();

      // 拖到一半：時間是 2:04（249 秒的一半），還沒有 seek。
      expect(
        find.text(formatDuration(const Duration(milliseconds: 124500))),
        findsOneWidget,
      );
      expect(find.text('1:36'), findsNothing);
      expect(playback.seeks, isEmpty);

      await gesture.up();
      await tester.pump();
      expect(playback.seeks, [const Duration(milliseconds: 124500)]);
    });
  });

  group('controls', () {
    playerTest('previous and next call the queue', (tester) async {
      await openPlayer(tester);

      await tester.tap(find.byKey(const Key('player-previous')));
      await tester.tap(find.byKey(const Key('player-next')));

      expect(queue.calls, ['previous', 'next']);
    });

    playerTest('previous does nothing on the first track with repeat off', (
      tester,
    ) async {
      await openPlayer(tester);

      await tester.tap(
        find.byKey(const Key('player-previous')),
        warnIfMissed: false,
      );
      expect(queue.calls, isEmpty);

      await tester.tap(find.byKey(const Key('player-next')));
      expect(queue.calls, ['next']);
    }, initialQueue: queueOf(current: 1));

    playerTest('next does nothing on the last track with repeat off', (
      tester,
    ) async {
      await openPlayer(tester);

      await tester.tap(
        find.byKey(const Key('player-next')),
        warnIfMissed: false,
      );
      expect(queue.calls, isEmpty);
    }, initialQueue: queueOf(current: 64));

    playerTest('shuffle and repeat toggle, and read as toggled when on', (
      tester,
    ) async {
      await openPlayer(tester);
      Finder button(String key) => find.byKey(Key(key));
      expect(
        tester.getSemantics(button('player-shuffle')),
        isSemantics(hasToggledState: true, isToggled: false),
      );
      expect(
        tester.getSemantics(button('player-repeat')),
        isSemantics(hasToggledState: true, isToggled: false),
      );

      await tester.tap(button('player-shuffle'));
      await tester.pump();
      expect(queue.calls, ['toggleShuffle']);
      expect(
        tester.getSemantics(button('player-shuffle')),
        isSemantics(hasToggledState: true, isToggled: true),
      );

      await tester.tap(button('player-repeat'));
      await tester.pump();
      expect(queue.calls, ['toggleShuffle', 'cycleRepeat']);
      expect(
        tester.getSemantics(button('player-repeat')),
        isSemantics(hasToggledState: true, isToggled: true),
      );
    }, semantics: true);
  });

  group('temporary play', () {
    final from = queueOf();
    const other = Track(
      ref: TrackRef(pluginId: 'demo', trackId: 'tmp'),
      title: 'Temp song',
      author: 'Someone',
      duration: Duration(minutes: 2),
    );
    for (final (name, size, platform) in [
      ('phone', phone, TargetPlatform.iOS),
      ('desktop', desktop, TargetPlatform.macOS),
    ]) {
      playerTest(
        '$name: only a ＋ tells it apart, and it queues the track',
        (tester) async {
          await openPlayer(tester, desktop: size == desktop);
          expect(find.textContaining('臨時'), findsNothing);
          await tester.tap(find.byKey(const Key('keep-track')).last);
          await tester.pump();
          expect(queue.calls, ['add tmp']);
        },
        size: size,
        platform: platform,
        initialQueue: from,
        initial: playing(other),
        temporary: TemporaryPlay.start([other]),
      );
    }

    playerTest(
      '＋ becomes a ✓ that takes it out again, by name too',
      (tester) async {
        await openPlayer(tester, desktop: true);
        queue.real = true;
        final keep = find.byKey(const Key('keep-track')).last;
        for (final (label, icon) in [
          ('加入佇列', FmpIcons.plus),
          ('從佇列移除', FmpIcons.check),
          ('加入佇列', FmpIcons.plus),
        ]) {
          expect(
            semanticsIn(tester, keep),
            isSemantics(label: label, isButton: true, isEnabled: true),
          );
          expect(
            tester
                .widget<FmpIcon>(
                  find.descendant(of: keep, matching: find.byType(FmpIcon)),
                )
                .icon,
            icon,
          );
          await tester.tap(keep);
          await tester.pump();
        }
      },
      size: desktop,
      platform: TargetPlatform.macOS,
      initialQueue: from,
      initial: playing(other),
      temporary: TemporaryPlay.start([other]),
      semantics: true,
    );

    playerTest(
      'a copy the queue already had is a ✓ that cannot be pressed',
      (tester) async {
        await openPlayer(tester, desktop: true);
        expect(
          semanticsIn(tester, find.byKey(const Key('keep-track')).last),
          isSemantics(label: '已在佇列裡', isEnabled: false, hasEnabledState: true),
        );
      },
      size: desktop,
      platform: TargetPlatform.macOS,
      initialQueue: from,
      initial: playing(song(9)),
      temporary: TemporaryPlay.start([song(9)]),
      semantics: true,
    );

    playerTest('a track of the queue has no ＋', (tester) async {
      await openPlayer(tester);
      expect(find.byType(KeepButton), findsNothing);
    });
  });

  group('queue', () {
    playerTest('phone: the queue dot shows the upcoming tracks and a row '
        'plays from there', (tester) async {
      await openPlayer(tester);

      await tester.tap(find.byKey(const Key('player-dot-queue')));
      await settle(tester);

      expect(queueInPlayer, findsOneWidget);
      expect(find.text('Song 7'), findsOneWidget);
      expect(find.text('Song 8'), findsOneWidget);
      // 播過的與正在播的不在「接下來」裡（正在播的在上面的小卡）。
      expect(find.text('Song 5'), findsNothing);

      await tester.tap(find.text('Song 8'));
      await tester.pump();
      // 目前第 6 首（index 5）：接下來的第 2 列（i = 1）是 index 7。
      expect(queue.calls, ['playAt 7']);
    });

    playerTest(
      'desktop: the queue toggle hides and shows the right column',
      (tester) async {
        await openPlayer(tester, desktop: true);
        expect(queueInPlayer, findsOneWidget);

        await tester.tap(find.byKey(const Key('player-queue-toggle')));
        await settle(tester);
        expect(queueInPlayer, findsNothing);

        await tester.tap(find.byKey(const Key('player-queue-toggle')));
        await settle(tester);
        expect(queueInPlayer, findsOneWidget);
      },
      size: desktop,
      platform: TargetPlatform.macOS,
    );
  });

  for (final (name, size, platform, side) in [
    ('desktop', desktop, TargetPlatform.macOS, 34.0),
    ('tablet', const Size(1180, 820), TargetPlatform.iOS, 44.0),
  ]) {
    playerTest(
      '$name: the queue button is an icon as large as its neighbours, and a '
      'screen reader hears its name and state',
      (tester) async {
        await openPlayer(tester, desktop: true);
        final toggle = find.byKey(const Key('player-queue-toggle'));
        expect(tester.getSize(toggle), Size.square(side));
        expect(
          tester.getSize(find.byKey(const Key('player-more'))),
          Size.square(side),
        );
        expect(
          tester
              .widget<FmpIcon>(
                find.descendant(of: toggle, matching: find.byType(FmpIcon)),
              )
              .icon,
          FmpIcons.queue,
        );
        expect(
          find.descendant(of: toggle, matching: find.byType(Text)),
          findsNothing,
        );
        expect(find.byTooltip('佇列'), findsWidgets);
        for (final on in [true, false]) {
          expect(
            semanticsIn(tester, toggle),
            isSemantics(
              label: '佇列',
              isButton: true,
              hasToggledState: true,
              isToggled: on,
              hasTapAction: true,
            ),
          );
          await tester.tap(toggle);
          await settle(tester);
        }
        expect(queueInPlayer, findsOneWidget);
      },
      size: size,
      platform: platform,
      semantics: true,
    );
  }

  playerTest(
    'the keyboard reaches the queue button, draws its ring and turns it off',
    (tester) async {
      await openPlayer(tester, desktop: true);
      final toggle = find.byKey(const Key('player-queue-toggle'));
      FocusRing ring() => tester.widget<FocusRing>(
        find.descendant(of: toggle, matching: find.byType(FocusRing)),
      );
      for (var i = 0; i < 80 && !ring().visible; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(ring().visible, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(queueInPlayer, findsNothing);
      expect(ring().visible, isTrue);
    },
    size: desktop,
    platform: TargetPlatform.macOS,
  );

  for (final width in [600.0, 720.0]) {
    playerTest(
      'at $width wide the volume slider covers neither the title, the source '
      'nor the progress bar',
      (tester) async {
        await openPlayer(tester, desktop: true);
        final source = find.byKey(const Key('player-signature'));
        final before = tester.getRect(source);
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: Offset.zero);
        await pointer.moveTo(
          tester.getCenter(find.byKey(const Key('volume-button')).last),
        );
        await settle(tester);
        final slider = tester.getRect(find.byKey(const Key('volume-slider')));
        for (final other in [
          before,
          tester.getRect(find.byType(PlayerTitle)),
          barRect(tester),
        ]) {
          expect(slider.overlaps(other), isFalse, reason: '$other $slider');
        }
        expect(tester.getRect(source), before);
        await pointer.removePointer();
        await settle(tester);
      },
      size: Size(width, 560),
      platform: TargetPlatform.macOS,
    );
  }

  group('layout', () {
    const long = '很長的標題要折成兩行才放得下，再長就要截斷，後面的字看不到也沒關係，完整標題在曲目資訊裡看得到';
    Track longSong(int n) => Track(
      ref: TrackRef(pluginId: 'demo', trackId: 's$n'),
      title: long,
      author: 'Artist $n',
      duration: const Duration(minutes: 4),
    );
    final longQueue = Queue.empty
        .add([for (var i = 1; i <= 12; i++) longSong(i)])
        .jumpTo(0);

    for (final size in const [
      Size(1280, 690),
      Size(1280, 560),
      Size(720, 560),
    ]) {
      playerTest(
        '${size.width.round()} x ${size.height.round()}: the left column fits '
        'with a two-line title, the cover shrinks and stays square',
        (tester) async {
          await openPlayer(tester, desktop: true);
          expect(tester.takeException(), isNull);
          final cover = tester.getSize(find.byType(PlayerCover));
          expect(cover.width, closeTo(cover.height, .01));
          expect(cover.width, inInclusiveRange(120, 360));
          expect(
            tester.getTopLeft(find.byType(PlayerCover)).dy,
            greaterThan(57),
          );
          expect(
            tester.getBottomLeft(find.byType(PlayerControls)).dy,
            lessThanOrEqualTo(size.height - 24),
          );
        },
        size: size,
        platform: TargetPlatform.macOS,
        initialQueue: longQueue,
      );
    }

    for (final (size, platform) in const [
      (phone, TargetPlatform.iOS),
      (Size(375, 667), TargetPlatform.iOS),
      (Size(820, 1180), TargetPlatform.iOS),
      (Size(1180, 820), TargetPlatform.iOS),
      (Size(1280, 800), TargetPlatform.windows),
    ]) {
      playerTest(
        '${platform.name} ${size.width.round()} x ${size.height.round()}: '
        'nothing overflows with text at 1.5 times',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = 1.5;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await settle(tester);
          tester.takeException();
          await openPlayer(tester, desktop: size.width >= 600);
          expect(tester.takeException(), isNull);
          final dot = find.byKey(const Key('player-dot-queue'));
          if (dot.evaluate().isNotEmpty) {
            await tester.tap(dot);
            await settle(tester);
            expect(tester.takeException(), isNull);
          }
        },
        size: size,
        platform: platform,
        initialQueue: longQueue,
      );
    }

    playerTest(
      'desktop: the cover grows to 560 in a large window, both columns '
      'start on one line',
      (tester) async {
        await openPlayer(tester, desktop: true);
        expect(
          tester.getSize(find.byType(PlayerCover)),
          const Size.square(560),
        );
        final header = find.descendant(
          of: queueInPlayer,
          matching: find.text('接下來'),
        );
        expect(
          tester.getCenter(header).dy,
          closeTo(tester.getTopLeft(find.byType(PlayerCover)).dy, 40),
        );
      },
      size: const Size(2560, 1440),
      platform: TargetPlatform.macOS,
    );

    playerTest('phone: the title takes two lines, queue rows are 72 high with '
        'one-line titles', (tester) async {
      await openPlayer(tester);
      final title = find.descendant(
        of: find.byType(PlayerTitle),
        matching: find.text(long),
      );
      expect(tester.getSize(title).height, 2 * 28);

      await tester.tap(find.byKey(const Key('player-dot-queue')));
      await settle(tester);
      final rows = find.descendant(
        of: queueInPlayer,
        matching: find.text(long),
      );
      expect(tester.getSize(rows.first).height, 20);
      expect(
        tester.getTopLeft(rows.at(1)).dy - tester.getTopLeft(rows.first).dy,
        72,
      );
      expect(tester.takeException(), isNull);
    }, initialQueue: longQueue);
  });

  /// 紫、藍底紅、純黑、純白、亮黃的封面，兩種主題：字和底都要有 4.5。
  group('contrast', () {
    final covers = {
      'purple': [0x7C3AED, 0x5B21B6, 0xD8B4FE, 0x3B0764],
      'red on blue': [0x14243C, 0xC83A30, 0xFFE0A0, 0x0A0F1A],
      'black': [0x000000, 0x000000, 0x000000, 0x000000],
      'white': [0xFFFFFF, 0xFFFFFF, 0xFFFFFF, 0xFFFFFF],
      'yellow': [0xFFDD00, 0xFFF59D, 0xFAB005, 0xFFDD00],
    };
    for (final theme in [ThemeMode.dark, ThemeMode.light]) {
      for (final MapEntry(key: name, value: cover) in covers.entries) {
        playerTest(
          'a $name cover in the ${theme.name} theme',
          (tester) async {
            await openPlayer(tester, desktop: true);
            for (final text in [
              find.descendant(
                of: find.byType(PlayerTitle),
                matching: find.text('Song 6'),
              ),
              find.descendant(
                of: find.byType(PlayerTitle),
                matching: find.text('Artist 6'),
              ),
              find.text('1:36'),
              find.text('Demo Source'),
              find.descendant(
                of: queueInPlayer,
                matching: find.text('Artist 9'),
              ),
            ]) {
              expect(
                await contrastIn(tester, text),
                greaterThanOrEqualTo(4.5),
                reason: '$text',
              );
            }
          },
          size: desktop,
          platform: TargetPlatform.macOS,
          theme: theme,
          cover: [
            for (final color in cover)
              Oklch.fromColor(Color(0xFF000000 | color)),
          ],
        );
      }
    }
  });

  /// 頁面點點（`DESIGN.md`〈狀態變化對照〉的選取）：點一個點換頁時寬度用
  /// spring，滑動時跟著位置走；減少動態效果時 out 280、不彈跳。
  group('page dots', () {
    /// 封面那個點的寬度；佇列是圖示，不變寬。
    double width(WidgetTester tester) => tester
        .getSize(
          find
              .descendant(
                of: find.byKey(const Key('player-dot-cover')),
                matching: find.byType(Container),
              )
              .last,
        )
        .width;

    Future<void> toQueue(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('player-dot-queue')));
      await settle(tester);
      expect(width(tester), 7);
    }

    /// 點封面的點後每一幀它的寬度，到 [total] 為止。
    Future<List<double>> widthsAfterTap(
      WidgetTester tester, {
      Duration total = const Duration(milliseconds: 600),
    }) async {
      await tester.tap(find.byKey(const Key('player-dot-cover')));
      await tester.pump();
      final widths = <double>[];
      for (var t = 0; t < total.inMilliseconds; t += 20) {
        await tester.pump(const Duration(milliseconds: 20));
        widths.add(width(tester));
      }
      return widths;
    }

    playerTest('tapping a dot stretches it on the spring, past 20 and back', (
      tester,
    ) async {
      await openPlayer(tester);
      await toQueue(tester);
      final widths = await widthsAfterTap(tester);
      expect(widths.reduce(math.max), greaterThan(20.1));
      expect(widths.last, 20);
    });

    playerTest('swiping, the dot follows the finger between the pages', (
      tester,
    ) async {
      await openPlayer(tester);
      final gesture = await tester.startGesture(const Offset(100, 300));
      await gesture.moveBy(const Offset(40, 0));
      await gesture.moveBy(const Offset(155, 0));
      await tester.pump();
      // 拉了大約半頁：在 7 和 20 之間。
      expect(width(tester), inExclusiveRange(9, 18));
      await gesture.up();
      await settle(tester);
    });

    playerTest(
      'with reduced motion tapping a dot widens it over out 280 without '
      'overshooting',
      (tester) async {
        await openPlayer(tester);
        await toQueue(tester);
        final widths = await widthsAfterTap(tester);
        expect(widths.first, inExclusiveRange(7, 20));
        expect(widths.reduce(math.max), 20);
        expect(widths[(280 ~/ 20) - 1], moreOrLessEquals(20, epsilon: .01));
      },
      reduceMotion: true,
    );
  });

  /// 換歌時封面交叉淡出（`DESIGN.md`〈狀態變化對照〉的內容替換）：迷你播放
  /// 器、播放膠囊、播放頁、右側面板；減少動態效果時照樣。
  group('cover cross-fade', () {
    /// [scope] 裡的封面在換歌途中：舊的與新的同時在，舊的半透明。
    void expectCrossFading(WidgetTester tester, Finder scope) {
      final fades = find.descendant(
        of: find.descendant(
          of: scope,
          matching: find.byKey(const Key('cover-cross-fade')),
        ),
        matching: find.byType(FadeTransition),
      );
      final values = [
        for (final f in tester.widgetList<FadeTransition>(fades))
          f.opacity.value,
      ];
      expect(
        values.where((v) => v > 0 && v < 1),
        isNotEmpty,
        reason: '$values',
      );
      expect(
        find
            .descendant(of: scope, matching: find.byType(Image))
            .evaluate()
            .length,
        greaterThanOrEqualTo(2),
      );
    }

    /// 換到 [n]：新封面解碼好（真的非同步）才開始交叉淡出，再到一半。
    Future<void> changeSongHalfway(WidgetTester tester, [int n = 7]) async {
      playback.set(playing(song(n, covers: true)));
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 140));
    }

    for (final reduced in [false, true]) {
      final suffix = reduced ? ' (reduced motion)' : '';
      playerTest(
        'phone: the mini player and the player cover cross-fade$suffix',
        (tester) async {
          await changeSongHalfway(tester);
          expectCrossFading(tester, find.byKey(const Key('mini-player')));
          await settle(tester);
          await openPlayer(tester);
          await changeSongHalfway(tester, 8);
          expectCrossFading(tester, find.byType(PlayerCover));
          await settle(tester);
        },
        initial: playing(song(6, covers: true)),
        reduceMotion: reduced,
      );

      playerTest(
        'desktop: the capsule and the panel covers cross-fade$suffix',
        (tester) async {
          await changeSongHalfway(tester);
          expectCrossFading(tester, find.byType(TransportBar));
          expectCrossFading(tester, find.byType(QueuePanel));
          await settle(tester);
        },
        size: desktop,
        platform: TargetPlatform.macOS,
        initial: playing(song(6, covers: true)),
        reduceMotion: reduced,
      );
    }
  });

  group('more menu', () {
    for (final (name, size, platform) in [
      ('phone', phone, TargetPlatform.iOS),
      ('desktop', desktop, TargetPlatform.macOS),
    ]) {
      playerTest(
        '$name: ⋮ lists track info, copy link and open in browser',
        (tester) async {
          await openPlayer(tester, desktop: size == desktop);

          await tester.tap(find.byKey(const Key('player-more')));
          await settle(tester);

          expect(find.text('曲目資訊'), findsOneWidget);
          expect(find.text('複製連結'), findsOneWidget);
          expect(find.text('在瀏覽器開啟'), findsOneWidget);
          expect(find.text('下一首播放'), findsNothing);
          expect(find.text('加入佇列'), findsNothing);
        },
        size: size,
        platform: platform,
      );
    }

    playerTest('a track without a url has only track info in ⋮', (
      tester,
    ) async {
      await openPlayer(tester);

      await tester.tap(find.byKey(const Key('player-more')));
      await settle(tester);

      expect(find.text('曲目資訊'), findsOneWidget);
      expect(find.text('複製連結'), findsNothing);
    }, initial: playing(song(6, url: false)));
  });

  group('review follow-ups', () {
    playerTest(
      'the player shows the large cover and takes its colours from it',
      (tester) async {
        await openPlayer(tester);

        expect(requestedCovers, contains('https://example.com/c/6/large'));
        final big = tester.widgetList<Cover>(
          find.descendant(
            of: find.byType(PlayerCover),
            matching: find.byType(Cover),
          ),
        );
        expect(big.single.url, 'https://example.com/c/6/large');
      },
      initial: playing(song(6, covers: true)),
    );

    playerTest(
      'the queue toggle stays off after closing and reopening',
      (tester) async {
        await openPlayer(tester, desktop: true);
        await tester.tap(find.byKey(const Key('player-queue-toggle')));
        await settle(tester);
        expect(queueInPlayer, findsNothing);

        await closeByButton(tester);
        await openPlayer(tester, desktop: true);
        expect(queueInPlayer, findsNothing);
      },
      size: desktop,
      platform: TargetPlatform.macOS,
    );

    playerTest('pulling the cover pane down closes the player', (tester) async {
      await openPlayer(tester);
      await tester.drag(find.byType(PlayerCover), const Offset(0, 300));
      await settle(tester);

      expect(find.byType(PlayerPage), findsNothing);
    });

    playerTest('a short pull springs back and keeps the player open', (
      tester,
    ) async {
      await openPlayer(tester);
      await tester.timedDrag(
        find.byType(PlayerCover),
        const Offset(0, 60),
        const Duration(seconds: 1),
      );
      await settle(tester);

      expect(find.byType(PlayerPage), findsOneWidget);
    });

    playerTest('copying the link shows the toast on the player', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await openPlayer(tester);
      await tester.tap(find.byKey(const Key('player-more')));
      await settle(tester);
      await tester.tap(find.text(t.search.actions.copyLink));
      await settle(tester);

      expect(find.byType(PlayerPage), findsOneWidget);
      expect(find.text(t.search.actions.linkCopied), findsOneWidget);
    });
  });

  group('safe area', () {
    for (final (theme, icons) in [
      (ThemeMode.dark, Brightness.light),
      (ThemeMode.light, Brightness.dark),
    ]) {
      playerTest(
        'the status bar icons are ${icons.name} in the ${theme.name} theme',
        (tester) async {
          await openPlayer(tester);

          expect(SystemChrome.latestStyle?.statusBarIconBrightness, icons);
        },
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        theme: theme,
      );
    }

    playerTest(
      'the background fills the screen while the controls stay inside the '
      'safe area',
      (tester) async {
        await openPlayer(tester);

        expect(
          tester.getRect(find.byType(PlayerBackground)),
          const Rect.fromLTWH(0, 0, 390, 844),
        );
        expect(
          tester.getTopLeft(find.byKey(const Key('player-collapse'))).dy,
          greaterThanOrEqualTo(59),
        );
        expect(
          tester.getBottomLeft(find.byKey(const Key('player-dot-cover'))).dy,
          lessThanOrEqualTo(844 - 34),
        );
      },
      padding: const EdgeInsets.only(top: 59, bottom: 34),
    );
  });

  playerTest(
    'closing fades the player away before it reaches the capsule',
    (tester) async {
      await openPlayer(tester, desktop: true);
      await tester.tap(find.byKey(const Key('player-collapse')));
      final seen = <(double, double)>[];
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        final fade = find.byKey(PlayerReveal.fadeKey);
        if (fade.evaluate().isEmpty) break;
        final box = tester.renderObject<RenderClipRRect>(
          find.byKey(const Key('player-reveal')),
        );
        seen.add((
          box.clipper!.getClip(box.size).height,
          tester.widget<FadeTransition>(fade).opacity.value,
        ));
      }
      expect(seen.first.$2, 1);
      expect(seen.last.$2, lessThan(.03));
      // 外框縮得最快的那幾格也不會一次掉太多；到膠囊大小時早就透明了。
      for (var i = 1; i < seen.length; i++) {
        expect((seen[i - 1].$2 - seen[i].$2).abs(), lessThan(.2));
      }
    },
    size: desktop,
    platform: TargetPlatform.macOS,
  );

  for (final size in const [
    phone,
    Size(720, 720),
    Size(800, 600),
    desktop,
    Size(2560, 1440),
  ]) {
    playerTest(
      'the macOS window buttons stay put and clear of the top bar at $size',
      (tester) async {
        final phone = size.width < 600;
        await openPlayer(tester, desktop: !phone);
        expect(
          tester
              .getRect(find.byKey(const Key('player-collapse')))
              .overlaps(trafficLightsOrigin & const Size(60, 14)),
          isFalse,
        );
        expect(
          [
            for (final call in windowCalls)
              if (call.method == 'setTrafficLights') call.arguments,
          ],
          [
            {'x': 18.0, 'y': 22.0},
          ],
        );
      },
      size: size,
      platform: TargetPlatform.macOS,
    );
  }

  playerTest(
    'in full screen the collapse button sits as far from its edge as the '
    'buttons on the right, and goes back when full screen ends',
    (tester) async {
      Future<void> fullScreen(bool value) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'fmp/window',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('setFullScreen', value),
          ),
          null,
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      double left() =>
          tester.getRect(find.byKey(const Key('player-collapse'))).left;
      double right() =>
          desktop.width -
          tester.getRect(find.byKey(const Key('player-queue-toggle'))).right;

      await openPlayer(tester, desktop: true);
      expect(left(), 96);
      await fullScreen(true);
      expect(left(), right());
      await fullScreen(false);
      expect(left(), 96);
    },
    size: desktop,
    platform: TargetPlatform.macOS,
  );

  group('accessibility', () {
    playerTest(
      'keyboard: Tab shows a focus ring and Enter presses the button',
      (tester) async {
        await openPlayer(tester, desktop: true);
        final visibleRing = find.byWidgetPredicate(
          (w) => w is FocusRing && w.visible,
        );
        expect(visibleRing, findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(visibleRing, findsOneWidget);

        // 往後選到「下一首」，Enter 按下。
        final onNext = find.descendant(
          of: find.byKey(const Key('player-next')),
          matching: visibleRing,
        );
        for (var i = 0; i < 30 && onNext.evaluate().isEmpty; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(onNext, findsOneWidget);
        expect(queue.calls, isEmpty);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(queue.calls, ['next']);
      },
      size: desktop,
      platform: TargetPlatform.macOS,
    );

    playerTest(
      'phone: the top buttons, the five controls and the progress bar are at '
      'least 44 x 44',
      (tester) async {
        await openPlayer(tester);

        // 進度條的點擊區：高 44，寬是整條。
        expect(barRect(tester).height, greaterThanOrEqualTo(44));
        expect(barRect(tester).width, greaterThanOrEqualTo(44));
        for (final key in [
          'player-collapse',
          'player-more',
          'player-shuffle',
          'player-previous',
          'player-play',
          'player-next',
          'player-repeat',
        ]) {
          final size = tester.getSize(find.byKey(Key(key)));
          expect(size.width, greaterThanOrEqualTo(44), reason: key);
          expect(size.height, greaterThanOrEqualTo(44), reason: key);
        }
      },
    );

    playerTest('phone: both page dots are at least 44 x 44', (tester) async {
      await openPlayer(tester);

      for (final key in ['player-dot-queue', 'player-dot-cover']) {
        final size = tester.getSize(find.byKey(Key(key)));
        expect(size.width, greaterThanOrEqualTo(44), reason: key);
        expect(size.height, greaterThanOrEqualTo(44), reason: key);
      }
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    }, semantics: true);

    playerTest(
      'reduced motion: the panes cross-fade instead of sliding, and the route '
      'fades in',
      (tester) async {
        await tester.tap(find.byKey(const Key('mini-player')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          opacityAbove(tester, find.byType(PlayerPage)),
          inExclusiveRange(0, 1),
        );
        expect(
          find.ancestor(
            of: find.byType(PlayerPage),
            matching: find.byType(PlayerReveal),
          ),
          findsOneWidget,
        );
        expect(revealClip(tester), isNull);
        await settle(tester);

        expect(find.byKey(const Key('player-pages')), findsNothing);
        expect(find.byType(PlayerCover), findsOneWidget);

        await tester.tap(find.byKey(const Key('player-dot-queue')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        // 淡入淡出到一半：兩個畫面同時在、都半透明。
        expect(
          opacityAbove(tester, find.byType(PlayerCover)),
          inExclusiveRange(0, 1),
        );
        expect(opacityAbove(tester, queueInPlayer), inExclusiveRange(0, 1));
        await settle(tester);
        expect(find.byType(PlayerCover), findsNothing);
        expect(queueInPlayer, findsOneWidget);
        expect(find.byKey(const Key('player-panes-fade')), findsOneWidget);
      },
      reduceMotion: true,
    );

    playerTest('with motion on, the panes are a PageView', (tester) async {
      await openPlayer(tester);
      expect(find.byKey(const Key('player-pages')), findsOneWidget);
    });

    playerTest(
      'Tab goes round the whole page with exactly one focus ring at every '
      'step',
      (tester) async {
        await openPlayer(tester, desktop: true);
        final ring = find.byWidgetPredicate((w) => w is FocusRing && w.visible);
        final stops = <Rect>[];
        do {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(ring, findsOneWidget, reason: 'step ${stops.length + 1}');
          stops.add(tester.getRect(ring));
        } while (stops.length < 40 &&
            (stops.length == 1 || stops.last != stops.first));
        // 收起、更多、佇列；「接下來」、清單的 ⋯ 與清單；膠囊、喇叭；五個控制；再回到第一個。
        expect(stops, hasLength(14));
      },
      size: desktop,
      platform: TargetPlatform.macOS,
    );
  });
}

/// 狀態由測試設定的播放；記下 seek 與播放鍵。
class _FakePlayback extends Playback {
  _FakePlayback(this._initial);

  final PlaybackState? _initial;
  final seeks = <Duration>[];
  int playPauses = 0;

  @override
  PlaybackState? build() => _initial;

  void clear() => state = null;

  void set(PlaybackState next) => state = next;

  @override
  Future<void> playPause() async => playPauses++;

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  void preloadNext(Track? track) {}
}

/// 佇列由測試給定；記下按了什麼，隨機與循環照真的改佇列。
class _FakeQueue extends QueueController {
  _FakeQueue(this._initial);

  final Queue _initial;
  final calls = <String>[];

  /// 加入真的改佇列。
  bool real = false;

  @override
  Queue build() => _initial;

  @override
  Future<void> next() async => calls.add('next');

  @override
  Future<void> previous() async => calls.add('previous');

  @override
  Future<void> add(List<Track> tracks) async {
    calls.add('add ${tracks.single.ref.trackId}');
    if (real) await super.add(tracks);
  }

  @override
  Future<void> playAt(int index) async => calls.add('playAt $index');

  @override
  void move(int from, int to) => calls.add('move $from $to');

  @override
  void toggleShuffle() {
    calls.add('toggleShuffle');
    super.toggleShuffle();
  }

  @override
  void cycleRepeat() {
    calls.add('cycleRepeat');
    super.cycleRepeat();
  }
}

/// 1×1 透明的 PNG：測試不載入真的封面。
final _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGBgAAAABQABpfZFQAAAAABJRU5ErkJggg==',
);

/// 1×1 純紅的 PNG。
final _redPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
);

/// 一直載入中的圖。
class _NeverLoads extends ImageProvider<_NeverLoads> {
  @override
  Future<_NeverLoads> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _NeverLoads key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(Completer<ImageInfo>().future);
}

/// 畫面上純紅的像素有幾個。
Future<int> redPixels(WidgetTester tester) async {
  final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
  final bytes = await tester.runAsync(() async {
    final view = tester.view;
    final image = await layer.toImage(Offset.zero & view.physicalSize);
    final data = await image.toByteData();
    image.dispose();
    return data!;
  });
  var red = 0;
  for (var i = 0; i < bytes!.lengthInBytes; i += 4) {
    if (bytes.getUint8(i) > 230 &&
        bytes.getUint8(i + 1) < 40 &&
        bytes.getUint8(i + 2) < 40) {
      red++;
    }
  }
  return red;
}

/// 臨時播放由測試給定。
class _FixedTemporary extends TemporaryPlayHolder {
  _FixedTemporary(this._initial);

  final TemporaryPlay? _initial;

  @override
  TemporaryPlay? build() => _initial;
}

/// [text] 那一塊畫出來的最亮與最暗的像素之間的對比（WCAG）：測試的字型是
/// 實心方塊，兩者就是字與底。
Future<double> contrastIn(WidgetTester tester, Finder text) async {
  final rect = tester.getRect(text);
  final view = tester.binding.renderViews.single;
  final layer = view.debugLayer! as OffsetLayer;
  final bytes = await tester.runAsync(() async {
    final image = await layer.toImage(rect);
    final data = await image.toByteData();
    image.dispose();
    return data!;
  });
  var (dark, light) = (1.0, 0.0);
  for (var i = 0; i < bytes!.lengthInBytes; i += 4) {
    final y = Color.fromARGB(
      255,
      bytes.getUint8(i),
      bytes.getUint8(i + 1),
      bytes.getUint8(i + 2),
    ).computeLuminance();
    dark = math.min(dark, y);
    light = math.max(light, y);
  }
  return (light + .05) / (dark + .05);
}
