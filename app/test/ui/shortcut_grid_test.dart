import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁的捷徑（決定 0170、0172）。
void main() {
  final calls = <String>[];

  Future<void> pump(
    WidgetTester tester,
    double width, {
    int count = 6,
    NowState? now,
    int newCount = 0,
  }) async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    calls.clear();
    tester.view
      ..physicalSize = Size(width, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildTheme(
              brightness: Brightness.dark,
              density: Density.ofWindow(width),
            ),
            home: Scaffold(
              body: ShortcutGrid(
                tiles: [
                  for (var i = 0; i < count; i++)
                    ShortcutTile(
                      title: 'List $i',
                      coverUrl: null,
                      now: i == 0 ? now : null,
                      newCount: i == 0 ? newCount : 0,
                      onOpen: () => calls.add('open $i'),
                      onPlay: () => calls.add('play $i'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  final tiles = find.byType(ShortcutTile);
  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  for (final (width, columns, height) in const [
    (900.0, 3, 68.0),
    (1099.0, 3, 68.0),
    (1100.0, 3, 108.0),
    (390.0, 2, 60.0),
  ]) {
    testWidgets('$width wide: $columns columns, at most six', (tester) async {
      await pump(tester, width, count: 8);
      expect(tiles, findsNWidgets(6));
      expect({
        for (var i = 0; i < 6; i++) tester.getTopLeft(tiles.at(i)).dx,
      }, hasLength(columns));
      expect(tester.getSize(tiles.first).height, height);
    }, variant: desktop);
  }

  testWidgets('fewer tiles keep their size', (tester) async {
    await pump(tester, 900, count: 2);
    expect(tester.getSize(tiles.first).width, closeTo((900 - 24) / 3, .01));
  }, variant: desktop);

  testWidgets('a click opens; the button that comes with the mouse plays', (
    tester,
  ) async {
    await pump(tester, 900);
    expect(find.byTooltip('播放').hitTestable(), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(tiles.first));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('播放').hitTestable());
    await tester.tap(find.text('List 0'));
    expect(calls, ['play 0', 'open 0']);
    await mouse.removePointer();
  }, variant: desktop);

  testWidgets('the keyboard opens with Enter, and Tab reaches play', (
    tester,
  ) async {
    await pump(tester, 900, now: NowState.playing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(calls, ['open 0', 'play 0']);
    expect(find.byTooltip('暫停').hitTestable(), findsOneWidget);
  }, variant: desktop);

  testWidgets('the tiles are one stop: arrows move between them, Tab goes to '
      'the play button of the one it is on', (tester) async {
    await pump(tester, 900, count: 5);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<String> on() async {
      calls.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      return calls.single;
    }

    await press(LogicalKeyboardKey.tab);
    expect(await on(), 'open 0');
    for (final (key, now) in [
      (LogicalKeyboardKey.arrowLeft, 0),
      (LogicalKeyboardKey.arrowUp, 0),
      (LogicalKeyboardKey.arrowRight, 1),
      (LogicalKeyboardKey.arrowDown, 4),
      (LogicalKeyboardKey.arrowDown, 4),
      (LogicalKeyboardKey.arrowUp, 1),
      (LogicalKeyboardKey.arrowRight, 2),
      // 下面那列只有兩格：到最後一格。
      (LogicalKeyboardKey.arrowDown, 4),
      (LogicalKeyboardKey.home, 0),
      (LogicalKeyboardKey.end, 4),
    ]) {
      await press(key);
      expect(await on(), 'open $now', reason: key.keyLabel);
    }
    await press(LogicalKeyboardKey.tab);
    expect(await on(), 'play 4');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await press(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(await on(), 'open 4');
  }, variant: desktop);

  testWidgets('a phone has no play button; what plays has the equalizer', (
    tester,
  ) async {
    await pump(tester, 390, now: NowState.playing);
    expect(find.byType(Equalizer), findsOneWidget);
    expect(find.byTooltip('播放').hitTestable(), findsNothing);
    await tester.tap(tiles.first);
    expect(calls, ['open 0']);
  });

  testWidgets('new songs are counted under the name', (tester) async {
    await pump(tester, 390, newCount: 3);
    expect(find.text('新 3 首'), findsOneWidget);
    await pump(tester, 390);
    expect(find.textContaining('新 '), findsNothing);
  });
}
