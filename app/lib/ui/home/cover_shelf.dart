import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁可以橫捲的正方形封面（根目錄 `DESIGN.md` 5.1、6.5）：整組從視窗左緣
/// 排起，第一張對齊頁面左緣 [leading]，往左捲時從側欄底下過。
///
/// 排成兩列、一起捲：榜短，只有一列時常用的視窗高度下，封面到不了播放列
/// 底下。
///
/// 鍵盤的 Tab 依序走完再離開；拿到焦點的那張自己捲到整張看得到的地方
/// （[_reveal]）。滑鼠怎麼捲都不管。
class CoverShelf extends StatelessWidget {
  const CoverShelf({
    super.key,
    required this.tracks,
    required this.leading,
    required this.trailing,
    required this.onPlay,
    required this.onMenu,
  });

  final List<Track> tracks;
  final double leading;
  final double trailing;
  final ValueChanged<Track> onPlay;
  final void Function(Track track, Offset at) onMenu;

  static const _size = 168.0;
  static const _rows = 2;
  static const _gap = 16.0;

  /// 鍵盤的焦點外框畫到卡片外面這麼多；捲動區上下留著，外框才不會被裁掉。
  static const _ring = FocusRing.offset + FocusRing.width;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final columns = (tracks.length / _rows).ceil();
    final rows = [
      for (var from = 0; from < tracks.length; from += columns)
        tracks.sublist(from, math.min(from + columns, tracks.length)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(leading, 30, trailing, 10 - _ring),
          child: Semantics(
            header: true,
            child: Text(
              context.t.home.coverShelf,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                letterSpacing: 0,
                color: colors.label,
              ),
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            key: const Key('cover-shelf'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(vertical: _ring),
            // 一列只有 5 張，寬視窗裡一次就排得下；至少留一個側欄的寬度可以捲，
            // 封面才到得了側欄底下。
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: box.maxWidth + leading),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 20,
                children: [
                  for (final row in rows)
                    Padding(
                      padding: EdgeInsets.only(left: leading, right: trailing),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: _gap,
                        children: [
                          for (final track in row) _card(context, track),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 把拿到焦點的 [card] 連外框捲到看得到的地方：橫的讓出側欄（[leading]）與
  /// 右邊距，直的讓出頂列與播放列。框架走 Tab 時也會捲，但它不知道畫面邊緣
  /// 蓋著這些東西，往前走時也不把左邊畫面外的捲回來。
  void _reveal(BuildContext card) {
    final insets = ShellInsets.of(card);
    final bar = ShellInsets.topBarOf(card);
    final target = card.findRenderObject()!;
    final across = RenderAbstractViewport.of(target);
    final down = RenderAbstractViewport.of(across.parent);
    final row = Scrollable.of(card);
    _scrollInto(row.position, across, target, leading, trailing);
    _scrollInto(
      Scrollable.of(row.context).position,
      down,
      target,
      // 頂列底下還有 24 高的淡出（`home_page.dart` 的 `.edge-top`）。
      bar.top + bar.height + 24,
      insets.bottom,
    );
  }

  /// 捲到 [target] 離 [viewport] 的頭尾至少 [before]、[after]；已經在裡面就
  /// 不動，放不下時先顧開頭。
  static void _scrollInto(
    ScrollPosition position,
    RenderAbstractViewport viewport,
    RenderObject target,
    double before,
    double after,
  ) {
    final last = viewport.getOffsetToReveal(target, 0).offset - before;
    final first = viewport.getOffsetToReveal(target, 1).offset + after;
    final to = math
        .min(last, math.max(first, position.pixels))
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (to != position.pixels) position.jumpTo(to);
  }

  Widget _card(BuildContext context, Track track) {
    final colors = context.fmpColors;
    return Builder(
      builder: (card) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onFocusChange: (focused) {
          if (focused) _reveal(card);
        },
        child: GestureDetector(
          excludeFromSemantics: true,
          onSecondaryTapUp: (details) => onMenu(track, details.globalPosition),
          child: ShellButton(
            onTap: () => onPlay(track),
            focusRadius: 12,
            builder: (context, _) => SizedBox(
              width: _size,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 清單用的小圖只有 160 見方，放到這麼大會糊，用大圖。
                  Cover(url: track.largestCoverUrl, size: _size, radius: 12),
                  const SizedBox(height: 8),
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 17 / 13,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0,
                      color: colors.label,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Row(
                    children: [
                      SourceMarkIcon(pluginId: track.ref.pluginId, size: 13),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          track.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 16 / 12,
                            letterSpacing: 0,
                            color: colors.label2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
