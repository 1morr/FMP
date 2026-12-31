import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';

/// 外殼導覽到得了的地方（brief〈介面〉）：三個分頁加上獨立的搜尋；佇列
/// 在右側面板與播放頁裡，不是一頁（決定 0138、0139）。
enum Destination {
  home('/home', FmpIcons.home),
  library('/library', FmpIcons.library),
  settings('/settings', FmpIcons.settings),
  search('/search', FmpIcons.search);

  const Destination(this.path, this.icon);

  final String path;
  final FmpIcons icon;

  /// 導覽膠囊的項目，照稿的順序。
  static const tabs = [home, library, settings];

  /// 路徑對到的地方：自己的歌單算在音樂庫裡，其他對不到的是首頁。
  static Destination of(String path) => localPlaylistAt(path) != null
      ? library
      : values.firstWhere((d) => d.path == path, orElse: () => home);

  String label(Translations t) => switch (this) {
    home => t.shell.nav.home,
    library => t.shell.nav.library,
    settings => t.shell.nav.settings,
    search => t.shell.nav.search,
  };
}
