import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/mix/mix.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/home/mix_card.dart';
import 'package:fmp/ui/home/mix_cover_stack.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:material_ui/material_ui.dart';

import '../playback/combinations/fakes.dart' show FakeHost, Outside, SilentLog;
import '../support/a11y.dart';
import '../support/fake_audio_backend.dart';
import '../support/fake_charts.dart';
import '../support/fake_mix.dart';
import '../support/fake_network.dart';
import '../support/motion.dart' as motion;

/// 首頁最上面的隨心聽大卡（決定 0170）：真的挑歌與佇列，音源與播放器是假的。
void main() {
  final now = DateTime(2026, 12, 31);
  const phone = Size(390, 844);
  const desktop = Size(1280, 800);
  late FakeHost host;
  late FakeCharts charts;

  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    host = FakeHost(Outside(), () => now, (_) {});
  });
  tearDown(() {
    LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale);
  });

  ChartsState withSongs(int count) => ChartsState(
    charts: [
      chartOf(host.plugins.first.manifest, [
        for (var i = 0; i < count; i++)
          Track(
            ref: TrackRef(
              pluginId: host.plugins.first.manifest.id,
              trackId: '$i',
            ),
            title: 'Song $i',
            author: 'Artist $i',
          ),
      ], at: now),
    ],
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(WidgetTester tester, Size size, {int songs = 40}) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    charts = FakeCharts(withSongs(songs));
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(SilentLog()),
          pluginHostProvider.overrideWith((_) => host),
          networkCheckProvider.overrideWithValue(FakeNetwork()),
          audioBackendProvider.overrideWithValue(FakeAudioBackend()),
          chartsProvider.overrideWith(() => charts),
          chartsClockProvider.overrideWithValue(() => now),
        ],
      ),
    );
    await settle(tester);
  }

  final card = find.byType(MixCardView);
  Finder inCard(Finder matching) =>
      find.descendant(of: card, matching: matching);
  String title(WidgetTester tester) =>
      tester.widgetList<Text>(inCard(find.textContaining('Song '))).last.data!;
  PlaybackState? playback(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(FmpApp)))
          .read(playbackProvider);
  final covers = find.descendant(
    of: find.byType(MixCoverStack),
    matching: find.byType(Cover),
  );

  // 尺寸照定案樣稿的 notes。
  for (final (size, width, height) in const [
    (Size(1280, 800), 485.0, 228.0),
    (Size(720, 900), 584.0, 228.0),
    (Size(390, 844), 350.0, 212.0),
  ]) {
    final variant = size == phone
        ? TargetPlatformVariant.only(TargetPlatform.iOS)
        : TargetPlatformVariant.only(TargetPlatform.macOS);
    testWidgets('$size: the card and the shortcuts beside or below it', (
      tester,
    ) async {
      await start(tester, size);
      final at = tester.getRect(card);
      expect(at.height, height);
      expect(at.width, closeTo(width, 20));
      final grid = tester.getRect(find.byType(ShortcutGrid));
      if (size == desktop) {
        expect(grid.left, at.right + 16);
        expect(grid.top, at.top);
      } else {
        expect(grid.top, at.bottom + 16);
        expect(grid.left, at.left);
      }
      expect(tester.takeException(), isNull);
    }, variant: variant);
  }

  testMac('play starts the song on the card and becomes pause', (tester) async {
    await start(tester, desktop);
    final shown = title(tester);
    await tester.tap(find.byTooltip('播放隨心聽'));
    await settle(tester);
    expect(playback(tester)!.track.title, shown);
    expect(playback(tester)!.playing, isTrue);
    expect(title(tester), shown);
    await tester.tap(inCard(find.byTooltip('暫停')));
    await settle(tester);
    expect(playback(tester)!.playing, isFalse);
  });

  testMac('another song: the top cover flies off while the next moves up', (
    tester,
  ) async {
    await start(tester, desktop);
    final before = title(tester);
    final first = tester.getCenter(covers.last);
    await tester.tap(find.byTooltip('換一首'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(covers, findsNWidgets(4));
    expect(tester.getCenter(covers.last).dx, lessThan(first.dx - 10));
    final leaving = tester.widget<Opacity>(
      find.ancestor(of: covers.last, matching: find.byType(Opacity)).first,
    );
    expect(leaving.opacity, inExclusiveRange(0, 1));
    await settle(tester);
    expect(covers, findsNWidgets(3));
    expect(tester.getCenter(covers.last), first);
    expect(title(tester), isNot(before));
    expect(playback(tester), isNull);
  });

  testMac('with reduced motion it just changes', (tester) async {
    motion.reduceMotion(tester);
    await start(tester, desktop);
    await tester.tap(find.byTooltip('換一首'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(covers, findsNWidgets(3));
  });

  testMac('pressed many times in a row it settles on three covers', (
    tester,
  ) async {
    await start(tester, desktop);
    for (var i = 0; i < 12; i++) {
      await tester.tap(find.byTooltip('換一首'));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await settle(tester);
    expect(covers, findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testMac('one song: nothing to change to', (tester) async {
    await start(tester, desktop, songs: 1);
    expect(find.byTooltip('播放隨心聽'), findsOneWidget);
    expect(find.byTooltip('換一首'), findsNothing);
    expect(covers, findsOneWidget);
  });

  testMac('nothing to pick: no card; it fades in once there are songs', (
    tester,
  ) async {
    await start(tester, desktop, songs: 0);
    expect(card, findsNothing);
    charts.show(withSongs(9));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(card, findsOneWidget);
    expect(opacityAbove(tester, card), inExclusiveRange(0, 1));
    await settle(tester);
    expect(opacityAbove(tester, card), 1);
  });

  testMac('while the next card is being picked the old one stays', (
    tester,
  ) async {
    Future<void> show(MixCard? card) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pluginHostProvider.overrideWith((_) => host),
            ...withoutMix,
          ],
          child: TranslationProvider(
            child: MaterialApp(
              theme: buildTheme(
                brightness: Brightness.dark,
                density: Density.pointer,
              ),
              home: Scaffold(body: MixCardView(source: null, card: card)),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    final tracks = withSongs(3).charts.single.chart!.tracks;
    await show(MixCard(tracks: tracks, canSkip: true));
    await show(null);
    expect(find.text('Song 0'), findsOneWidget);
  });

  testMac('Tab goes to play, then another song, then the shortcuts', (
    tester,
  ) async {
    await start(tester, desktop);
    final order = <String>[];
    for (var i = 0; i < 25; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) continue;
      if (focused.findAncestorWidgetOfExactType<MixCardView>() != null) {
        order.add('card');
      } else if (focused.findAncestorWidgetOfExactType<ShortcutGrid>() !=
          null) {
        order.add('shortcuts');
        break;
      }
    }
    expect(order, ['card', 'card', 'shortcuts']);
  });

  testMac('from one above the other to side by side: the buttons fit at '
      'every width', (tester) async {
    await start(tester, const Size(850, 800));
    final stacked = <bool>{};
    for (var width = 850; width <= 870; width++) {
      tester.view.physicalSize = Size(width.toDouble(), 800);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$width');
      stacked.add(
        tester.getRect(find.byType(ShortcutGrid)).top >
            tester.getRect(card).bottom,
      );
    }
    expect(stacked, {true, false});
  });

  testMac('playing opens the panel and the card moves above the shortcuts: '
      'the focus stays, Tab goes on to another song', (tester) async {
    await start(tester, desktop);
    Rect at(Type type) => tester.getRect(find.byType(type));
    expect(at(ShortcutGrid).top, at(MixCardView).top);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    while (FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<MixCardView>() ==
        null) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    final focused = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(playback(tester)!.playing, isTrue);
    expect(at(ShortcutGrid).top, greaterThan(at(MixCardView).bottom));
    expect(FocusManager.instance.primaryFocus, focused);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final next = FocusManager.instance.primaryFocus!.context!;
    expect(next.findAncestorWidgetOfExactType<MixCardView>(), isNotNull);
    expect(FocusManager.instance.primaryFocus, isNot(focused));
  });

  testWidgets('a phone: large enough to tap, readable', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(tester, phone);
    await expectAccessible(tester, touch: true);
    semantics.dispose();
  });

  testWidgets('a phone with very large text: nothing overflows', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.9;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await start(tester, phone);
    expect(tester.takeException(), isNull);
  });
}

double opacityAbove(WidgetTester tester, Finder finder) => tester
    .widgetList<FadeTransition>(
      find.ancestor(of: finder, matching: find.byType(FadeTransition)),
    )
    .fold(1, (value, fade) => value * fade.opacity.value);

void testMac(String description, WidgetTesterCallback body) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.macOS),
);
