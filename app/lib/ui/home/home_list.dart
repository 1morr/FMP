import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/ui/common/track_list.dart';

/// 首頁的一列。同一首歌可以同時在好幾張榜與最近播放，所以連著哪一段一起認：
/// 最近播放的 `chart` 是 null。
typedef HomeRow = ({ChartRef? chart, TrackRef track});

/// 首頁有兩張清單：榜卡上的歌，和最近播放。各是一個 Tab 停點，照畫面由上到下。
typedef HomeList = TrackListController<HomeRow>;

/// 排成格子的清單用方向鍵走：左右差 [across]、上下差 [down] 首；沒有那一首就不動。
KeyEventResult moveInGrid(
  HomeList list,
  HomeRow anchor,
  KeyEvent event, {
  required int across,
  required int down,
}) {
  final keys = HardwareKeyboard.instance;
  if (keys.isShiftPressed || keys.isAltPressed || keys.isMetaPressed) {
    return KeyEventResult.ignored;
  }
  final by = switch (event.logicalKey) {
    LogicalKeyboardKey.arrowLeft => -across,
    LogicalKeyboardKey.arrowRight => across,
    LogicalKeyboardKey.arrowUp => -down,
    LogicalKeyboardKey.arrowDown => down,
    _ => 0,
  };
  if (by == 0) return KeyEventResult.ignored;
  final to = list.order.indexOf(anchor) + by;
  if (to >= 0 && to < list.order.length) list.moveTo(list.order[to]);
  return KeyEventResult.handled;
}
