import 'package:flutter/widgets.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/ui/common/cover_shelf.dart' show SectionTitle;
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/track_list.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/home_list.dart';

/// 首頁的「最近播放」（決定 0170）：由左到右、由上到下，最新的在最前面。順序變了
/// 交叉淡出。
class RecentSection extends StatelessWidget {
  const RecentSection({
    super.key,
    required this.tracks,
    required this.onColumns,
    required this.list,
  });

  final List<Track> tracks;

  /// 排版時告訴外面分成幾欄。
  final ValueChanged<int> onColumns;
  final HomeList list;

  /// 列底比封面往外多出來的，封面才和標題對齊；這一段比頁面的內容左右各多出這麼多。
  static const rowInset = FmpSpace.s2;

  static int columnsIn(double width, {required bool touch}) => touch
      ? 1
      : width >= 1500
      ? 4
      : width > 720
      ? 3
      : 2;

  /// 分成 [columns] 欄時列出幾首。
  static int shownCount(int columns) => switch (columns) {
    1 => 6,
    3 => 9,
    _ => 8,
  };

  @override
  Widget build(BuildContext context) {
    final touch = FormFactor.of(context).widthClass == WidthClass.narrow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: rowInset),
          child: SectionTitle(context.t.home.recent),
        ),
        const SizedBox(height: FmpSpace.s3),
        PreservedSwitcher(
          child: LayoutBuilder(
            key: ValueKey([for (final t in tracks) t.ref.logId].join('\n')),
            builder: (context, box) {
              final columns = columnsIn(
                box.maxWidth - 2 * rowInset - InterfaceScale.slackOf(context),
                touch: touch,
              );
              onColumns(columns);
              final shown = tracks.take(shownCount(columns)).toList();
              return Column(
                children: [
                  for (var from = 0; from < shown.length; from += columns)
                    Row(
                      spacing: FmpSpace.s4,
                      children: [
                        for (var i = from; i < from + columns; i++)
                          Expanded(
                            child: i < shown.length
                                ? _row(context, shown[i])
                                : const SizedBox.shrink(),
                          ),
                      ],
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, Track track) {
    final touch = FormFactor.of(context).density == Density.touch;
    final HomeRow id = (chart: null, track: track.ref);
    return TrackListRow(
      key: ValueKey(('recent', track.ref)),
      controller: list,
      id: id,
      builder: (context, state) => TrackRow(
        track: track,
        height: touch ? TrackRow.touchHeight : TrackRow.height66,
        inset: rowInset,
        selected: state.selected,
        focused: state.focused,
        selectedRow: state.selectedRow,
        onMenu: touch ? null : (at) => list.openMenu(id, at),
        onSelect: ({required toggle, required range}) =>
            list.click(id, toggle: toggle, range: range),
      ),
    );
  }
}
