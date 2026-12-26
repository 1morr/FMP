import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/search/search_page.dart';
import 'package:fmp/ui/search/search_rows.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:material_ui/material_ui.dart';

/// 從外殼進搜尋頁，不管現在是哪種寬度：手機點搜尋圓鈕，中寬度點細欄的
/// 搜尋項目，桌面點側欄的搜尋欄。integration_test 在各平台的視窗大小不同，
/// 也用這個。
Future<void> openSearch(WidgetTester tester) async {
  final label = t.shell.nav.search;
  final orb = find.byTooltip(label);
  final railItem = find.text(label);
  await tester.tap(
    orb.evaluate().isNotEmpty
        ? orb
        : railItem.evaluate().isNotEmpty
        ? railItem.first
        : find.byType(TextField),
  );
  // 不用 pumpAndSettle：頁面上可能有不停的動畫（載入中的轉圈）。
  for (var i = 0; i < 20 && find.byType(SearchPage).evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(find.byType(SearchPage), findsOneWidget);
}

/// 搜尋結果第 [index] 首（從 0 數）的那一列：觸控是 [SearchTouchRow]、
/// 滑鼠是 [SearchTableRow]，都以曲目身分（`ValueKey<TrackRef>`）為鍵。
Finder searchResultAt(int index) =>
    find.byWidgetPredicate((w) => w.key is ValueKey<TrackRef>).at(index);

/// [searchResultAt] 那一列的曲目。
Track searchResultTrack(WidgetTester tester, int index) =>
    switch (tester.widget(searchResultAt(index))) {
      SearchTouchRow(:final track) || SearchTableRow(:final track) => track,
      final other => throw StateError('not a search result: $other'),
    };

/// [searchResultAt] 那一列的曲名。
String searchResultTitle(WidgetTester tester, int index) =>
    searchResultTrack(tester, index).title;

/// 臨時播放搜尋結果 [result]：點一下就播（決定 0141）。
Future<void> playSearchResult(WidgetTester tester, Finder result) =>
    tester.tap(result);

/// 讓佇列（[UpNext]）出現，不管現在是哪種寬度：桌面與中寬度叫出右側面板，
/// 手機打開播放頁滑到佇列（決定 0138、0139）。要有正在播的歌。
Future<void> openQueue(WidgetTester tester) async {
  final queue = find.byType(UpNext).hitTestable();
  if (queue.evaluate().isNotEmpty) return;
  final button = find.byKey(const Key('queue-button'));
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button);
  } else {
    await tester.tap(find.byKey(const Key('mini-player')));
    await _pumpFor(tester, const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('player-dot-queue')));
  }
  await _pumpFor(tester, const Duration(seconds: 1));
  expect(find.byType(UpNext), findsOneWidget);
}

/// 手機看完佇列收起播放頁；其他寬度什麼都不用做。
Future<void> closeQueue(WidgetTester tester) async {
  final collapse = find.byKey(const Key('player-collapse'));
  if (collapse.evaluate().isEmpty) return;
  await tester.tap(collapse);
  await _pumpFor(tester, const Duration(seconds: 1));
}

/// 從外殼切到導覽的 [destination]，不管現在是哪種寬度：側欄、細欄、手機的
/// 分頁列都點它的名稱；手機在搜尋頁時分頁列收成返回圓鈕（「回到<進搜尋前的
/// 分頁>」），先點它回到分頁列。
Future<void> openDestination(
  WidgetTester tester,
  Destination destination,
) async {
  final tab = find.text(destination.label(t));
  if (tab.evaluate().isEmpty) {
    final backTo = {
      for (final tab in Destination.tabs) t.shell.nav.backTo(tab: tab.label(t)),
    };
    await tester.tap(
      find.byWidgetPredicate((w) => w is Tooltip && backTo.contains(w.message)),
    );
    // 等分頁列從圓鈕變回來；變形中的分頁點不到。
    await _pumpFor(tester, const Duration(seconds: 1));
  }
  await tester.tap(tab.first);
  await _pumpFor(tester, const Duration(seconds: 1));
}

/// 一直 pump 到過了 [duration]；integration_test 裡每一下真的等 50ms。不用
/// `pumpAndSettle`：頁面上可能有不停的動畫。
Future<void> _pumpFor(WidgetTester tester, Duration duration) async {
  for (var i = 0; i * 50 < duration.inMilliseconds; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
