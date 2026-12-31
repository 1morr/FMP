import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/library/library_view.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/library/library_page.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 接著 `playlists_run.dart`，同一份資料重開：名稱、歌的順序、移除的、刪掉的、側欄
/// 的順序、排序與樣子都還在。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('playlists are as they were left', (tester) async {
    final run = await RealRun.launch(tester, keepData: true);
    final desktop = defaultTargetPlatform == TargetPlatform.macOS;
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    final names = [for (final p in container.read(playlistsProvider)!) p.name];
    expect(names, desktop ? ['乙', '通勤路上', '甲'] : ['甲', '乙', '通勤路上']);
    expect(container.read(librarySortProvider), LibrarySort.recent);
    expect(
      container.read(libraryLayoutProvider(!desktop)),
      desktop ? LibraryLayout.list : LibraryLayout.wall,
    );
    await openDestination(tester, Destination.library);
    await run.step('library-after-restart');
    final mine = container
        .read(playlistsProvider)!
        .firstWhere((p) => p.name == '通勤路上');
    await tester.tap(
      find
          .descendant(of: find.byType(LibraryPage), matching: find.text('通勤路上'))
          .first,
    );
    await run.waitFor(find.byType(PlaylistView));
    await run.wait(const Duration(seconds: 1));
    await run.step('playlist-after-restart');
    expect(
      find.descendant(
        of: find.byType(PlaylistView),
        matching: find.byType(TrackRow),
      ),
      findsNWidgets(mine.trackCount),
    );
  });
}
