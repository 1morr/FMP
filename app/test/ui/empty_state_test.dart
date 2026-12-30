import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/library/library_page.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:material_ui/material_ui.dart';

import '../support/shell.dart';

/// 音樂庫沒有歌單（根目錄 `DESIGN.md` 第 12 節、決定 0150）：三張疊起來的灰色
/// 卡片，下面一句話，整組水平置中。搜尋找不到的在 `search_page_test.dart`。
void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.zhTw));
  tearDown(
    () => LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale),
  );

  for (final (name, size, mouse, gap, titleSize) in [
    ('phone', const Size(390, 844), false, 96.0, 20.0),
    ('tablet', const Size(820, 1180), false, 96.0, 20.0),
    ('medium window', const Size(960, 720), true, 120.0, 17.0),
    ('wide', const Size(1280, 800), true, 120.0, 17.0),
  ]) {
    testWidgets('$name: a library without playlists shows three stacked cards '
        'above one line', (tester) async {
      if (mouse) debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(buildRoot());
        await tester.pumpAndSettle();
        await openDestination(tester, Destination.library);

        Finder card(String which) => find.byKey(Key('empty-library-$which'));
        final front = tester.getRect(card('front'));
        final title = find.text('還沒有歌單');
        expect(front.size, const Size(128, 128));
        final heading = find.descendant(
          of: find.byType(LibraryPage),
          matching: find.text('音樂庫'),
        );
        expect(front.top - tester.getRect(heading).bottom, gap);
        expect(tester.getRect(title).top - front.bottom, 32);
        expect(tester.getCenter(title).dx, moreOrLessEquals(front.center.dx));
        expect(tester.widget<Text>(title).style!.fontSize, titleSize);

        // 兩側的從前面那張後面各露出一截，左右對稱。
        final center = front.center;
        for (final (which, way) in [('left', -1), ('right', 1)]) {
          final side = tester.getCenter(card(which));
          expect(side.dx, moreOrLessEquals(center.dx + way * 56, epsilon: .01));
          expect(side.dy, moreOrLessEquals(center.dy, epsilon: .01));
        }

        final icon = tester.widget<FmpIcon>(
          find.descendant(of: card('front'), matching: find.byType(FmpIcon)),
        );
        expect(icon.size, 44);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('with three songs heard the stack is their covers, the latest in '
      'front; it fades over from the grey cards', (tester) async {
    Track track(String id) => Track(
      ref: TrackRef(pluginId: 'p', trackId: id),
      title: id,
      author: 'A',
    );
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          savedPlayHistoryProvider.overrideWithValue([track('b'), track('c')]),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await openDestination(tester, Destination.library);
    final covers = find.descendant(
      of: find.byType(LibraryPage),
      matching: find.byType(Cover),
    );
    expect(covers, findsNothing);
    final before = tester.getRect(find.byKey(const Key('empty-library-front')));

    ProviderScope.containerOf(tester.element(find.byType(LibraryPage)))
        .read(playHistoryProvider.notifier)
        .record(track('a'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 140));
    final fade = tester.widget<FadeTransition>(
      find
          .ancestor(of: covers.first, matching: find.byType(FadeTransition))
          .first,
    );
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(covers, findsNWidgets(3));
    expect(
      tester.getRect(find.byKey(const Key('empty-library-front'))),
      before,
    );
  });
}
