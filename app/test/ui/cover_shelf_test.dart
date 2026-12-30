import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:material_ui/material_ui.dart';

/// 封面架與封面卡片（根目錄 `DESIGN.md` 第 11 節、決定 0141）。還沒有歌單與
/// 播放紀錄，首頁上還沒有它；接上時行為照這裡。
void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.zhTw));
  tearDown(
    () => LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale),
  );

  Track track(int n) => Track(
    ref: TrackRef(pluginId: 'demo', trackId: '$n'),
    title: 'Song $n',
    author: 'Artist $n',
  );

  late _FakeQueue queue;

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Size size, {
    int count = 20,
    double below = 0,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    queue = _FakeQueue();
    final shelf = CoverShelf(
      title: 'Shelf',
      insets: const EdgeInsets.symmetric(horizontal: 24),
      count: count,
      itemBuilder: (_, i, size) => CoverCard.track(track(i), size: size),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [queueProvider.overrideWith(() => queue)],
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildTheme(
              brightness: Brightness.dark,
              density: Density.ofWindow(size.width),
            ),
            home: Scaffold(
              body: below == 0
                  ? shelf
                  : ListView(
                      // 首頁也是整頁都留著，捲出去的不卸掉。
                      scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
                      children: [
                        shelf,
                        SizedBox(height: below),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(CoverShelf)));
  }

  final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

  test('a row holds whole covers: 144 up, 184 up from 1400', () {
    for (final (width, count) in [(600.0, 3), (952.0, 6), (1500.0, 7)]) {
      final grid = coverGrid(width);
      expect(grid.count, count, reason: '$width');
      expect(
        grid.count * grid.size + (grid.count - 1) * CoverShelf.gap,
        closeTo(width, .001),
      );
    }
  });

  testWidgets('a row that fits whole ends at the right edge; one that does '
      'not leaves room for the next', (tester) async {
    await pump(tester, const Size(1000, 400), count: 6);
    expect(
      tester.getRect(find.byType(CoverCard).last).right,
      closeTo(1000 - 24, .01),
    );
    await pump(tester, const Size(1000, 400), count: 7);
    expect(
      1000 - 24 - tester.getRect(find.byType(CoverCard).at(6)).left,
      closeTo(28, .01),
    );
  }, variant: desktop);

  testWidgets('the arrows turn one row, and the one at the end cannot be '
      'pressed', (tester) async {
    final container = await pump(tester, const Size(1000, 400));
    double left(int n) => tester.getTopLeft(find.text('Song $n')).dx;
    final forward = find.byTooltip('往後翻');
    final back = find.byTooltip('往前翻');
    expect(left(0), 24);
    // 箭頭靠右，和最後一張封面的右緣對齊。
    expect(tester.getRect(forward).right, 1000 - 24);
    expect(back.hitTestable(), findsNothing);
    expect(container.read(sideSeeThroughProvider), isFalse);

    await tester.tap(forward);
    await tester.pumpAndSettle();
    // 一排六張：第七張到最前面。封面從側欄底下過，側欄要真的玻璃。
    expect(left(6), closeTo(24, .001));
    expect(back.hitTestable(), findsOneWidget);
    expect(container.read(sideSeeThroughProvider), isTrue);

    await tester.tap(forward);
    await tester.pumpAndSettle();
    await tester.tap(forward);
    await tester.pumpAndSettle();
    expect(forward.hitTestable(), findsNothing);
  }, variant: desktop);

  // 翻過頁的封面排捲出畫面後還算「有封面在側欄底下」，側欄的玻璃就一直開著
  // （決定 0157）；整段 GPU 的門檻抓不到。
  testWidgets('a turned shelf stops counting as under the side bar once it '
      'scrolls off the page, and counts again when it is back', (tester) async {
    final container = await pump(tester, const Size(1000, 400), below: 2000);
    await tester.tap(find.byTooltip('往後翻'));
    await tester.pumpAndSettle();
    expect(container.read(sideSeeThroughProvider), isTrue);

    final page = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .firstWhere((s) => s.position.axis == Axis.vertical)
        .position;
    final height = tester.getSize(find.byType(CoverShelf)).height;
    page.jumpTo(height - 10);
    await tester.pump();
    expect(container.read(sideSeeThroughProvider), isTrue);
    page.jumpTo(height + 10);
    await tester.pump();
    expect(container.read(sideSeeThroughProvider), isFalse);
    page.jumpTo(0);
    await tester.pump();
    expect(container.read(sideSeeThroughProvider), isTrue);
  }, variant: desktop);

  testWidgets('no arrows when everything fits', (tester) async {
    await pump(tester, const Size(1000, 400), count: 4);
    expect(find.byTooltip('往後翻'), findsNothing);
  }, variant: desktop);

  testWidgets('on a phone there are no arrows and the next cover peeks out', (
    tester,
  ) async {
    await pump(tester, const Size(390, 400));
    expect(find.byTooltip('往後翻'), findsNothing);
    final third = tester.getRect(find.text('Song 2'));
    expect(third.left, lessThan(390));
  });

  testWidgets('clicking a track plays it', (tester) async {
    await pump(tester, const Size(1000, 400));
    await tester.tap(find.text('Song 1'));
    await tester.pump();
    expect(queue.played, [track(1)]);
  }, variant: desktop);

  testWidgets('clicking a playlist opens it; only the button on its cover '
      'plays', (tester) async {
    final done = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildTheme(
              brightness: Brightness.dark,
              density: Density.pointer,
            ),
            home: Center(
              child: CoverCard.playlist(
                size: 160,
                coverUrl: null,
                title: 'Mine',
                detail: '12',
                onOpen: () => done.add('open'),
                onPlay: () => done.add('play'),
              ),
            ),
          ),
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(find.text('Mine')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mine'));
    await tester.tap(find.byTooltip('播放'));
    expect(done, ['open', 'play']);
  }, variant: desktop);
}

class _FakeQueue extends QueueController {
  final played = <Track>[];

  @override
  Future<void> playTemporarily(Track track) async => played.add(track);
}
