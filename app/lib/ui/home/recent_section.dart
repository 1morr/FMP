import 'dart:math' as math;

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
import 'package:fmp/ui/home/chart_section.dart';
import 'package:fmp/ui/home/home_list.dart';

/// 首頁的「最近播放」（根目錄 `DESIGN.md` 第 11 節）：和榜一樣分欄、先直後橫，
/// 三欄以上每欄 2 首，否則 3 首。順序變了交叉淡出。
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

  static int rowsIn(int columns) => columns >= 3 ? 2 : 3;

  /// 分成 [columns] 欄時列出幾首。
  static int shownCount(int columns) => columns * rowsIn(columns);

  @override
  Widget build(BuildContext context) {
    final touch = FormFactor.of(context).density == Density.touch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ChartSection.rowInset,
          ),
          child: SectionTitle(context.t.home.recent),
        ),
        const SizedBox(height: FmpSpace.s2),
        PreservedSwitcher(
          child: LayoutBuilder(
            key: ValueKey([for (final t in tracks) t.ref.logId].join('\n')),
            builder: (context, box) {
              final columns = ChartSection.columnsIn(
                box.maxWidth - InterfaceScale.slackOf(context),
              );
              onColumns(columns);
              final shown = math.min(tracks.length, shownCount(columns));
              return ChartSection.split(columns, rowsIn(columns), [
                for (final track in tracks.take(shown)) _row(track, touch),
              ]);
            },
          ),
        ),
      ],
    );
  }

  Widget _row(Track track, bool touch) {
    final HomeRow id = (chart: null, track: track.ref);
    return TrackListRow(
      key: ValueKey(('recent', track.ref)),
      controller: list,
      id: id,
      builder: (context, state) => TrackRow(
        track: track,
        height: touch ? TrackRow.touchHeight : TrackRow.height66,
        inset: ChartSection.rowInset,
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
