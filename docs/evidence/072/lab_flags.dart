// 票 072 的試驗開關。只複製進 build/072/ 底下的那一份，不進產品。沒有打補丁的
// 版本不讀它，全部維持原樣。
abstract final class Lab {
  /// 播放列的玻璃：full 原樣、lite 只模糊、off 實心填色、none 連邊光與陰影都不畫。
  static String bar = 'full';

  /// 側欄畫真的玻璃（現在的首頁沒有東西從它底下過，是固定填色）。
  static bool side = false;

  /// 畫出幾張榜；其他的留空白，捲動的距離不變。
  static int charts = 8;

  static bool covers = true;
  static bool equalizer = true;
  static bool progress = true;

  /// 右側的佇列面板；false 只剩底色。
  static bool panel = true;

  static void reset() {
    bar = 'full';
    side = false;
    charts = 8;
    covers = equalizer = progress = panel = true;
  }
}
