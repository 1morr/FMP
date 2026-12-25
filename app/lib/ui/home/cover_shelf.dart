import 'dart:math' as math;

import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁可以橫捲的正方形封面（根目錄 `DESIGN.md` 5.1、6.5）：整組從視窗左緣
/// 排起，第一張對齊頁面左緣 [leading]，往左捲時從側欄底下過。還沒捲時側欄
/// 底下鋪開頭那幾張的鏡像，只是裝飾，螢幕閱讀器讀不到。
///
/// 排成兩列、一起捲：榜短，只有一列時常用的視窗高度下，封面到不了播放列
/// 底下。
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
    const step = _size + _gap;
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
                    Stack(
                      children: [
                        for (
                          var i = 0;
                          i * step < leading && i < row.length;
                          i++
                        )
                          Positioned(
                            left: leading - step * (i + 1),
                            top: 0,
                            child: ExcludeSemantics(
                              child: Transform.flip(
                                flipX: true,
                                child: _cover(row[i]),
                              ),
                            ),
                          ),
                        Padding(
                          padding: EdgeInsets.only(
                            left: leading,
                            right: trailing,
                          ),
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
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 清單用的小圖只有 160 見方，放到這麼大會糊，用大圖。
  Widget _cover(Track track) =>
      Cover(url: track.largestCoverUrl, size: _size, radius: 12);

  Widget _card(BuildContext context, Track track) {
    final colors = context.fmpColors;
    return GestureDetector(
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
              _cover(track),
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
    );
  }
}
