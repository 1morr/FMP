import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/now_playing/transport_bar.dart';
import 'package:fmp/ui/settings/settings_controls.dart';
import 'package:fmp/ui/settings/settings_page.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:material_ui/material_ui.dart';

import '../support/motion.dart' as motion;
import '../support/shell.dart';

/// 設定頁：每個寬度一頁到底，改了立刻生效。保存與還原在
/// `test/app/settings_test.dart`。
void main() {
  const phone = Size(390, 844);
  const tablet = Size(820, 1180);
  const desktop = Size(1280, 800);

  setUp(() => LocaleSettings.setLocaleSync(AppLocale.zhTw));
  tearDown(
    () => LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(
    WidgetTester tester,
    Size size, {
    Map<String, String> saved = const {},
    bool reduceMotion = false,
    bool playing = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (reduceMotion) {
      motion.reduceMotion(tester);
    }
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          savedSettingsProvider.overrideWithValue(saved),
          if (playing)
            savedQueueProvider.overrideWithValue(
              SavedQueue(
                Queue.empty.add([
                  const Track(
                    ref: TrackRef(pluginId: 'bilibili', trackId: 'x'),
                    title: '夜に駆ける',
                    author: 'YOASOBI',
                    duration: Duration(minutes: 4),
                  ),
                ]),
                const Duration(seconds: 65),
              ),
            ),
          // 測試不走 Impeller；三級都要看得到，當成能折射的裝置。
          glassCanRefractProvider.overrideWithValue(true),
        ],
      ),
    );
    await settle(tester);
    await openDestination(tester, Destination.settings);
    await settle(tester);
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(SettingsPage)));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  /// 選單裡的項目（選單疊在頁面上面，同樣的字可能也在列尾）。
  Finder menuItem(String text) => find.text(text).last;

  /// 選單裡 [text] 那一項亮起來的底；沒亮就找不到。
  Finder litAround(String text) => find.ancestor(
    of: menuItem(text),
    matching: find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color != null &&
          (w.decoration as BoxDecoration).borderRadius != null,
    ),
  );

  Brightness brightness(WidgetTester tester) =>
      Theme.of(tester.element(find.byType(SettingsPage))).brightness;

  /// 畫面上每一塊玻璃畫成哪一級。
  Set<GlassTier> glassTiers(WidgetTester tester) => {
    for (final element in find.byType(Glass).evaluate())
      if (find
          .descendant(
            of: find.byWidget(element.widget),
            matching: find.byType(LiquidGlassLens),
          )
          .evaluate()
          .isNotEmpty)
        GlassTier.refract
      else if (find
          .descendant(
            of: find.byWidget(element.widget),
            matching: find.byType(LiquidGlassLite),
          )
          .evaluate()
          .isNotEmpty)
        GlassTier.standard
      else
        GlassTier.minimal,
  };

  group('phone', () {
    testWidgets('lists only appearance and playback', (tester) async {
      await start(tester, phone);

      for (final text in ['外觀', '語言', '玻璃效果', '播放', '臨時播放結束後']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      for (final text in ['強調色', '帳號', '插件', '音質', '歌詞', '儲存空間', '關於']) {
        expect(find.text(text), findsNothing, reason: text);
      }
      // 列尾是目前的值。
      expect(find.textContaining('跟隨系統（'), findsOneWidget);
      expect(find.text('完整'), findsOneWidget);
      expect(find.text('倒退 10 秒'), findsOneWidget);
    });

    testWidgets('the language menu switches every string at once', (
      tester,
    ) async {
      await start(tester, phone);

      await tap(tester, find.text('語言'));
      await tap(tester, menuItem('English'));

      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Settings'), findsWidgets);
    });

    testWidgets('choosing to follow the system goes back to the system '
        'language', (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      LocaleSettings.setLocaleSync(AppLocale.en);
      await start(tester, phone, saved: {'appearance.language': 'en'});

      await tap(tester, find.text('Language'));
      await tap(tester, menuItem('System'));

      expect(find.text('外观'), findsOneWidget);
    });

    testWidgets('following the system, the app changes language when the '
        'system does', (tester) async {
      await start(tester, phone);

      tester.platformDispatcher.localesTestValue = const [Locale('zh', 'CN')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await settle(tester);

      expect(find.text('外观'), findsOneWidget);
    });

    testWidgets('a chosen language stays when the system changes', (
      tester,
    ) async {
      await start(tester, phone, saved: {'appearance.language': 'zh-TW'});

      tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await settle(tester);

      expect(find.text('外觀'), findsOneWidget);
    });

    testWidgets('the glass menu explains each choice and switches every '
        'glass together', (tester) async {
      await start(tester, phone);
      expect(glassTiers(tester), {GlassTier.refract});

      await tap(tester, find.text('玻璃效果'));
      for (final hint in ['折射、模糊與高光', '只有模糊，沒有折射', '實心背景']) {
        expect(find.text(hint), findsOneWidget, reason: hint);
      }
      await tap(tester, menuItem('關閉'));

      expect(glassTiers(tester), {GlassTier.minimal});
      expect(find.text('關閉'), findsOneWidget);
    });

    testWidgets('the lit menu item on a phone is inset with round corners', (
      tester,
    ) async {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      await start(tester, phone);
      await tap(tester, find.text('臨時播放結束後'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(menuItem('不倒退')));
      await tester.pumpAndSettle();

      final lit = litAround('不倒退');
      final box = tester.getRect(lit.first);
      final menu = tester.getRect(
        find.ancestor(of: lit.first, matching: find.byType(Glass)).first,
      );
      expect(box.left - menu.left, 6);
      expect(menu.right - box.right, 6);
      final decoration =
          tester.widget<DecoratedBox>(lit.first).decoration as BoxDecoration;
      expect(decoration.borderRadius, BorderRadius.circular(16));
      // 字的位置不變。
      expect(tester.getTopLeft(find.text('不倒退')).dx - menu.left, 16);
    });

    testWidgets('the rewind menu offers the old choices and sets the '
        'temporary play rewind', (tester) async {
      await start(tester, phone);

      await tap(tester, find.text('臨時播放結束後'));
      for (final option in [
        '從頭播',
        '不倒退',
        '倒退 3 秒',
        '倒退 5 秒',
        '倒退 15 秒',
        '倒退 30 秒',
      ]) {
        expect(find.text(option), findsOneWidget, reason: option);
      }
      await tap(tester, menuItem('倒退 30 秒'));

      expect(
        containerOf(tester).read(temporaryPlayRewindProvider),
        const Duration(seconds: 30),
      );
      expect(find.text('倒退 30 秒'), findsOneWidget);
    });

    testWidgets('opens with the saved settings', (tester) async {
      await start(
        tester,
        phone,
        saved: {
          'appearance.theme': 'dark',
          // 舊版選過的強調色：不出錯，回到黑白。
          'appearance.accent': 'violet',
          'appearance.glass': 'lite',
          'playback.temporaryPlayRewindSeconds': '5',
        },
      );

      expect(brightness(tester), Brightness.dark);
      expect(
        tester.element(find.byType(SettingsPage)).fmpColors.accent,
        const Color(0xFFFFFFFF),
      );
      expect(glassTiers(tester), {GlassTier.standard});
      expect(find.text('倒退 5 秒'), findsOneWidget);
    });
  });

  group('desktop', () {
    testMac('shows every setting on one page', (tester) async {
      await start(tester, desktop);

      for (final text in ['外觀', '語言', '玻璃效果', '播放', '臨時播放結束後']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      for (final text in ['強調色', '帳號', '插件', '歌詞', '匯入歌單', '儲存空間', '關於']) {
        expect(find.text(text), findsNothing, reason: text);
      }
    });

    testMac('a theme tile applies at once', (tester) async {
      await start(tester, desktop);

      await tap(tester, find.bySemanticsLabel('深色'));

      expect(brightness(tester), Brightness.dark);
    });

    testMac('the glass choices explain each choice and apply', (tester) async {
      await start(tester, desktop);

      for (final hint in ['折射、模糊與高光', '只有模糊，沒有折射', '實心背景']) {
        expect(find.text(hint), findsOneWidget, reason: hint);
      }
      await tap(tester, find.text('輕量'));

      // 側欄底下沒有東西，畫的是玻璃會得到的顏色，看不出是哪一級；每塊玻璃
      // 一起換在手機那條看。
      expect(
        ProviderScope.containerOf(tester.element(find.byType(SettingsPage)))
            .read(glassEffectProvider),
        GlassTier.standard,
      );
    });

    testMac('the language popup names the system language', (tester) async {
      tester.platformDispatcher.localesTestValue = const [Locale('en', 'GB')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      LocaleSettings.setLocaleSync(AppLocale.en);
      await start(tester, desktop);

      expect(find.text('System (English)'), findsOneWidget);
      await tap(tester, find.text('System (English)'));
      await tap(tester, menuItem('简体中文'));
      expect(find.text('语言'), findsOneWidget);
    });

    testMac('⌘, opens the settings from any page', (tester) async {
      await start(tester, desktop);
      await openDestination(tester, Destination.home);
      expect(find.byType(HomePage), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await settle(tester);

      expect(find.byType(SettingsPage), findsOneWidget);
    });

    testWidgets('Ctrl+, opens the settings on Windows', (tester) async {
      await start(tester, desktop);
      await openDestination(tester, Destination.home);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(tester);

      expect(find.byType(SettingsPage), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  });

  group('layout', () {
    /// 每個選項與列（頁面上可點的每一塊）。
    Finder controls() => find.descendant(
      of: find.byType(SettingsPage),
      matching: find.byWidgetPredicate(
        (w) => w is SettingsChoice || w is SettingsRow,
      ),
    );

    for (final size in const [
      Size(1280, 800),
      Size(1200, 800),
      Size(800, 600),
      Size(720, 560),
      Size(600, 560),
      Size(390, 844),
      Size(320, 568),
    ]) {
      testMac('nothing sticks out at ${size.width}x${size.height}', (
        tester,
      ) async {
        // 320 寬時迷你播放器自己的「臨時」那行放不下，不是這頁的事。
        await start(tester, size, playing: size.width >= 390);

        expect(tester.takeException(), isNull);
        for (final element in controls().evaluate()) {
          final box = element.renderObject! as RenderBox;
          final rect = box.localToGlobal(Offset.zero) & box.size;
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(size.width));
        }
      });
    }

    // 擁有者 2026-12-27：選單開著時拖視窗，那一列移走了，選單留在原地。
    testWidgets('resizing the window closes an open menu and keeps the '
        'setting', (tester) async {
      await start(tester, const Size(1280, 800));
      await tap(tester, find.text('臨時播放結束後'));
      expect(menuItem('從頭播'), findsOneWidget);

      tester.view.physicalSize = const Size(1279, 800);
      await tester.pump();
      await tester.pump();
      expect(find.text('從頭播'), findsNothing);
      expect(
        containerOf(tester).read(temporaryPlayRewindProvider),
        const Duration(seconds: 10),
      );

      // 關掉之後還能再打開。
      await tap(tester, find.text('臨時播放結束後'));
      await tap(tester, menuItem('不倒退'));
      expect(
        containerOf(tester).read(temporaryPlayRewindProvider),
        Duration.zero,
      );
    });

    // 擁有者 2026-12-27：最大化時設定比播放列偏左。
    for (final size in const [Size(1700, 900), Size(2560, 1320)]) {
      testWidgets('in a large window the settings sit on the same centre line '
          'as the playback bar at $size', (tester) async {
        await start(tester, size, playing: true);
        final page = find.byType(SettingsPage);
        final title = tester.getRect(
          find.descendant(of: page, matching: find.text('設定')).first,
        );
        final group = tester.getRect(
          find.descendant(of: page, matching: find.byType(SettingsGroup)).first,
        );
        final bar = tester.getRect(find.byType(TransportBar));
        expect(
          (title.left + group.right) / 2,
          moreOrLessEquals(bar.center.dx, epsilon: 1),
        );
      });
    }

    testWidgets('touch controls take at least 44', (tester) async {
      for (final size in [phone, tablet]) {
        await start(tester, size);
        for (final element in controls().evaluate()) {
          final box = element.renderObject! as RenderBox;
          expect(box.size.shortestSide, greaterThanOrEqualTo(44));
        }
      }
    });

    testWidgets('only one title is left after scrolling and making the '
        'window taller', (tester) async {
      await start(tester, const Size(390, 480));
      double smallTitle() => tester
          .widget<FadeTransition>(
            find.descendant(
              of: find.byKey(const Key('settings-small-title')),
              matching: find.byType(FadeTransition),
            ),
          )
          .opacity
          .value;

      await tester.drag(find.byType(SettingsPage), const Offset(0, -200));
      await settle(tester);
      expect(smallTitle(), 1);

      tester.view.physicalSize = const Size(390, 1000);
      await settle(tester);
      expect(smallTitle(), 0);
    });
  });

  group('accessibility', () {
    void useKeyboard() {
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
    }

    for (final size in const [Size(800, 600), Size(720, 560)]) {
      testMac('tabbing twice around keeps every option in sight at '
          '${size.width}x${size.height}', (tester) async {
        await start(tester, size, playing: true);
        useKeyboard();

        final page = tester.element(find.byType(SettingsPage));
        final visits = <String, int>{};
        for (var i = 0; i < 80; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          await tester.pump();
          final ring = find.descendant(
            of: find.byType(SettingsPage),
            matching: find.byWidgetPredicate(
              (w) => w is FocusRing && w.visible,
            ),
          );
          if (ring.evaluate().isEmpty) continue;
          final name = tester
              .widget<Text>(
                find.descendant(of: ring, matching: find.byType(Text)).first,
              )
              .data!;
          visits.update(name, (n) => n + 1, ifAbsent: () => 1);
          final rect = tester.getRect(ring);
          final bar = ShellInsets.topBarOf(page);
          expect(rect.top, greaterThanOrEqualTo(bar.top), reason: name);
          expect(
            rect.bottom,
            lessThanOrEqualTo(size.height - ShellInsets.of(page).bottom),
            reason: name,
          );
        }
        expect(visits.keys, {
          '跟隨系統',
          '淺色',
          '深色',
          '語言',
          '完整',
          '輕量',
          '關閉',
          '臨時播放結束後',
        });
        expect(visits.values, everyElement(greaterThanOrEqualTo(2)));
      });
    }

    const rewinds = [
      '從頭播',
      '不倒退',
      '倒退 3 秒',
      '倒退 5 秒',
      '倒退 10 秒',
      '倒退 15 秒',
      '倒退 30 秒',
    ];
    List<String> litItems() => [
      for (final text in rewinds)
        if (litAround(text).evaluate().isNotEmpty) text,
    ];

    // 和 macOS 原生的選單一樣：點開時什麼都不亮，亮的跟著滑鼠走，移開就沒有。
    testMac('a menu opened with the mouse lights only what the pointer is on', (
      tester,
    ) async {
      await start(tester, desktop);
      useKeyboard();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: tester.getCenter(find.text('臨時播放結束後')));
      await mouse.down(tester.getCenter(find.text('臨時播放結束後')));
      await mouse.up();
      await settle(tester);
      expect(menuItem('不倒退'), findsOneWidget);
      expect(litItems(), isEmpty);

      await mouse.moveTo(tester.getCenter(menuItem('倒退 3 秒')));
      await settle(tester);
      expect(litItems(), ['倒退 3 秒']);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
      expect(litItems(), ['倒退 5 秒']);

      // 移開之後沒有東西亮著，↩ 也不會選到什麼。
      await mouse.moveTo(tester.getCenter(menuItem('倒退 15 秒')));
      await settle(tester);
      expect(litItems(), ['倒退 15 秒']);
      await mouse.moveTo(Offset.zero);
      await settle(tester);
      expect(litItems(), isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(menuItem('不倒退'), findsOneWidget);

      // 方向鍵從目前選到的那項開始；Esc 不管亮不亮都關得掉。
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
      expect(litItems(), ['倒退 10 秒']);
      await mouse.moveTo(tester.getCenter(menuItem('不倒退')));
      await mouse.moveTo(Offset.zero);
      await settle(tester);
      expect(litItems(), isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.text('不倒退'), findsNothing);
    });

    testMac('a menu opened with the keyboard lights the chosen item', (
      tester,
    ) async {
      await start(tester, desktop);
      useKeyboard();
      final row = find
          .ancestor(of: find.text('臨時播放結束後'), matching: find.byType(FocusRing))
          .first;
      for (var i = 0; i < 40 && !tester.widget<FocusRing>(row).visible; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(litItems(), ['倒退 10 秒']);
    });

    testMac('Enter chooses the focused theme', (tester) async {
      await start(tester, desktop);
      useKeyboard();
      final dark = find.ancestor(
        of: find.text('深色'),
        matching: find.byType(FocusRing),
      );
      for (var i = 0; i < 40 && !tester.widget<FocusRing>(dark).visible; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);

      expect(brightness(tester), Brightness.dark);
    });

    testWidgets('with reduced motion a settings menu appears at once', (
      tester,
    ) async {
      await start(tester, phone, reduceMotion: true);

      await tester.tap(find.text('玻璃效果'));
      await tester.pump();

      expect(menuItem('輕量').hitTestable(), findsOneWidget);
      final grow = tester.widget<Transform>(find.byKey(const Key('menu-grow')));
      expect(grow.transform.getMaxScaleOnAxis(), 1);
      final fade = tester.widget<GlassFade>(find.byType(GlassFade));
      expect(fade.opacity.value, 1);

      await tester.tapAt(const Offset(4, 4));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('menu-grow')), findsNothing);
    });
  });

  testMac('a new value cross-fades with the old one', (tester) async {
    await start(tester, desktop);
    await tap(tester, find.text('倒退 10 秒'));
    await tester.tap(menuItem('倒退 15 秒'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('倒退 10 秒'), findsWidgets);
    expect(find.text('倒退 15 秒'), findsWidgets);

    await settle(tester);
    expect(find.text('倒退 10 秒'), findsNothing);
    expect(find.text('倒退 15 秒'), findsOneWidget);
  });
}

/// 桌面密度（macOS）的測試；跑完由框架還原平台。
void testMac(String description, WidgetTesterCallback body) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.macOS),
);
