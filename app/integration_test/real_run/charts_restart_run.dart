import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/home/chart_shelf.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'driver.dart';

/// 接著 `charts_run.dart --fake` 的資料重開（票 086）：還是只看 YouTube；切回全部，
/// 每張榜都是存著的，常播的榜還在第二格。
///
///     dart run tool/real_run.dart -d macos --fake integration_test/real_run/charts_restart_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the source, the charts and the shortcuts are still there', (
    tester,
  ) async {
    final run = await RealRun.launch(tester, keepData: true);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    await run.waitFor(find.byType(ChartCard, skipOffstage: false));
    await run.wait(const Duration(seconds: 2));
    expect(find.byType(ChartCard, skipOffstage: false), findsNWidgets(2));
    await run.step('youtube-only');
    await tester.tap(find.widgetWithText(FilterChipButton, t.search.all).first);
    await run.wait(const Duration(seconds: 1));
    final charts = container.read(chartsProvider).charts;
    // 一小時內抓的不重抓：時間還是上一個情境的。
    final oldest = charts
        .map((c) => c.chart!.fetchedAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    // ignore: avoid_print -- 量到的留在實跑的輸出裡。
    print(
      '[charts] ${charts.length} saved charts, '
      '${charts.map((c) => c.chart!.tracks.length)} songs, '
      'fetched ${DateTime.now().difference(oldest).inSeconds}s ago',
    );
    expect(
      tester.widget<ShortcutTile>(find.byType(ShortcutTile).at(1)).title,
      endsWith(charts.last.declaration.title(t.$meta.locale.languageTag)),
    );
    await run.step('all');
  });
}
