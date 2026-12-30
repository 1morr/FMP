import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover_shelf.dart' show SectionTitle;
import 'package:fmp/ui/common/expanding_rows.dart';
import 'package:fmp/ui/common/fmp_button.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/source_error_card.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/common/track_list.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/home_list.dart';
import 'package:fmp/ui/search/search_parts.dart' show searchErrorReason;
import 'package:material_ui/material_ui.dart';

/// 「這是 n 分鐘／小時／天前的榜」。不到 1 分鐘算 1 分鐘。
String chartAgeText(Translations t, Duration age) {
  if (age < const Duration(hours: 1)) {
    return t.home.age.minutes(n: math.max(1, age.inMinutes));
  }
  if (age < const Duration(days: 1)) return t.home.age.hours(n: age.inHours);
  return t.home.age.days(n: age.inDays);
}

/// 一個音源抓榜失敗的原因（brief〈錯誤、log 與診斷〉的錯誤分類）。
String chartErrorReason(Translations t, AppError error, String source) =>
    switch (error) {
      RateLimited() || NetworkError() => searchErrorReason(t, error, source),
      _ => t.home.error.failed,
    };

/// 榜名，照 App 的語言（ADR 0039 的 `chartTitle`）。
String chartTitleOf(BuildContext context, PluginManifest manifest) =>
    manifest.chartTitle(context.t.$meta.locale.languageTag) ?? manifest.name;

/// 首頁上一個音源的排行榜（根目錄 `DESIGN.md` 第 11 節）：標題是榜名加音源符號，
/// 底下分欄，每欄 [rowsPerColumn] 首、先直後橫，欄寬至少 [_columnMin]、最多三欄，
/// 內容寬 [_fourFrom] 以上四欄。只有一欄時先列一欄，其他的就地展開。
///
/// 有榜就畫榜，這次重抓失敗時標題下面寫明它是多久以前的；沒有榜時失敗畫說明，
/// 其他畫骨架。骨架換成榜（或說明）時交叉淡出。
class ChartSection extends ConsumerWidget {
  const ChartSection({
    super.key,
    required SourceChart this.source,
    required this.expanded,
    required VoidCallback this.onExpand,
    required VoidCallback this.onRetry,
    required ValueChanged<int> this.onColumns,
    required HomeList this.list,
  });

  /// 插件還在載入，還不知道有哪些音源：只有骨架。
  const ChartSection.starting({super.key})
    : source = null,
      expanded = false,
      onExpand = null,
      onRetry = null,
      onColumns = null,
      list = null;

  static const rowsPerColumn = 5;
  static const _columnMin = 320.0;
  static const _fourFrom = 1500.0;

  /// 列底比封面往外多出來的，封面才和標題對齊。
  /// 這一段比頁面的內容左右各多出這麼多，標題與說明自己內縮回來。
  static const rowInset = FmpSpace.s2;

  final SourceChart? source;
  final bool expanded;
  final VoidCallback? onExpand;
  final VoidCallback? onRetry;

  /// 排版時告訴外面分成幾欄。
  final ValueChanged<int>? onColumns;
  final HomeList? list;

  static int columnsIn(double width) =>
      width >= _fourFrom ? 4 : (width / _columnMin).floor().clamp(1, 3);

  /// 分成 [columns] 欄時列出幾名。
  static int shownCount({required int columns, required bool expanded}) =>
      columns == 1 && expanded ? chartLength : columns * rowsPerColumn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = this.source;
    final chart = source?.chart;
    final error = source?.error;
    final touch = FormFactor.of(context).density == Density.touch;
    final Widget body;
    if (chart != null) {
      body = _rows((columns) => _tracks(context, chart.tracks, columns, touch));
    } else if (error != null) {
      body = _Failed(source: source!, error: error, onRetry: onRetry!);
    } else {
      body = _rows(
        (columns) => split(columns, rowsPerColumn, [
          for (var i = 0; i < columns * rowsPerColumn; i++)
            _SkeletonRow(
              key: ValueKey(('chart skeleton', i + 1)),
              rank: i + 1,
              touch: touch,
            ),
        ]),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: rowInset),
          child: source == null
              ? const SizedBox(height: SectionTitle.height)
              : SectionTitle(
                  chartTitleOf(context, source.manifest),
                  mark: SourceMarkIcon(pluginId: source.manifest.id, size: 18),
                ),
        ),
        if (chart != null && error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: rowInset),
            child: _StaleNote(
              source: source!,
              error: error,
              fetchedAt: chart.fetchedAt,
            ),
          ),
        const SizedBox(height: FmpSpace.s2),
        PreservedSwitcher(
          child: KeyedSubtree(
            key: ValueKey((chart != null, chart == null && error != null)),
            child: body,
          ),
        ),
      ],
    );
  }

  Widget _rows(Widget Function(int columns) builder) => LayoutBuilder(
    builder: (context, box) {
      final columns = columnsIn(box.maxWidth - InterfaceScale.slackOf(context));
      onColumns?.call(columns);
      return builder(columns);
    },
  );

  /// [rows] 分成 [columns] 欄，每欄 [perColumn] 列，先直後橫。
  static Widget split(int columns, int perColumn, List<Widget> rows) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: FmpSpace.s4,
    children: [
      for (var c = 0; c < columns; c++)
        Expanded(
          child: Column(
            children: rows.skip(c * perColumn).take(perColumn).toList(),
          ),
        ),
    ],
  );

  Widget _tracks(
    BuildContext context,
    List<Track> tracks,
    int columns,
    bool touch,
  ) {
    Widget row(int i) {
      final track = tracks[i];
      final HomeRow id = (chart: source!.manifest.id, track: track.ref);
      return TrackListRow(
        key: ValueKey(('chart', i, track.ref)),
        controller: list!,
        id: id,
        builder: (context, state) => TrackRow(
          track: track,
          rank: i + 1,
          height: touch ? TrackRow.touchHeight : TrackRow.chartHeight,
          inset: rowInset,
          selected: state.selected,
          focused: state.focused,
          selectedRow: state.selectedRow,
          onMenu: touch ? null : (at) => list!.openMenu(id, at),
          onSelect: ({required toggle, required range}) =>
              list!.click(id, toggle: toggle, range: range),
        ),
      );
    }

    final shown = math.min(tracks.length, columns * rowsPerColumn);
    final first = split(columns, rowsPerColumn, [
      for (var i = 0; i < shown; i++) row(i),
    ]);
    if (columns > 1 || tracks.length <= shown) return first;
    final t = context.t.home;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        first,
        ExpandingRows(
          expanded: expanded,
          child: Column(
            children: [for (var i = shown; i < tracks.length; i++) row(i)],
          ),
        ),
        const SizedBox(height: FmpSpace.s2),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: rowInset),
          child: FmpButton(
            label: expanded
                ? t.showLess
                : t.showMore(from: shown + 1, to: tracks.length),
            trailingIcon: expanded ? FmpIcons.chevU : FmpIcons.chevD,
            size: FmpButtonSize.small,
            touchTarget: true,
            onTap: onExpand,
          ),
        ),
      ],
    );
  }
}

/// 標題下面的一行：這次抓不到，畫的是多久以前的榜。
class _StaleNote extends ConsumerWidget {
  const _StaleNote({
    required this.source,
    required this.error,
    required this.fetchedAt,
  });

  final SourceChart source;
  final AppError error;
  final DateTime fetchedAt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final colors = context.fmpColors;
    final offline = error is NetworkError;
    final age = ref.watch(chartsClockProvider)().difference(fetchedAt);
    return Row(
      children: [
        FmpIcon(
          offline ? FmpIcons.wifi : FmpIcons.warn,
          size: 14,
          color: offline ? colors.label2 : colors.warn,
        ),
        const SizedBox(width: FmpSpace.s1),
        Expanded(
          child: Text(
            [
              offline
                  ? t.home.offline
                  : t.home.notUpdated(source: source.manifest.name),
              chartAgeText(t, age),
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.fmpText.sub.copyWith(
              letterSpacing: 0,
              color: colors.label2,
            ),
          ),
        ),
      ],
    );
  }
}

/// 從沒抓到過、這次也抓不到：原因與「重試」（只重抓這個音源）。
class _Failed extends StatelessWidget {
  const _Failed({
    required this.source,
    required this.error,
    required this.onRetry,
  });

  final SourceChart source;
  final AppError error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final name = source.manifest.name;
    return SourceErrorCard(
      pluginId: source.manifest.id,
      title: t.home.error.title(source: name),
      reason: chartErrorReason(t, error, name),
      retryLabel: t.search.error.retry,
      onRetry: onRetry,
      margin: const EdgeInsets.symmetric(horizontal: ChartSection.rowInset),
    );
  }
}

/// 第一次打開就沒有網路：每個音源都沒抓到過時合成一張說明。
class OfflineCharts extends StatelessWidget {
  const OfflineCharts({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return SourceErrorCard(
      pluginId: null,
      title: t.home.error.offlineTitle,
      reason: t.home.error.offlineBody,
      retryLabel: t.search.error.retry,
      onRetry: onRetry,
      margin: const EdgeInsets.symmetric(horizontal: ChartSection.rowInset),
    );
  }
}

/// 載入中的一列：名次先出現，封面與兩行字是灰塊，位置同 [TrackRow]。
class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow({super.key, required this.rank, required this.touch});

  final int rank;
  final bool touch;

  static const _widths = [.72, .55, .80, .62, .68];

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final width = _widths[(rank - 1) % _widths.length];
    Widget block(double height, double factor) => FractionallySizedBox(
      widthFactor: factor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: colors.fill,
          borderRadius: BorderRadius.circular(6),
        ),
      ),
    );
    return Container(
      height: touch ? TrackRow.touchHeight : TrackRow.chartHeight,
      padding: const EdgeInsets.symmetric(horizontal: ChartSection.rowInset),
      child: Row(
        children: [
          SizedBox(
            width: TrackRow.rankWidth,
            child: Text(
              '$rank',
              maxLines: 1,
              style: TextStyle(
                fontSize: 13,
                letterSpacing: 0,
                color: colors.label4,
              ).tabular,
            ),
          ),
          Container(
            width: TrackRow.coverOf(touch: touch),
            height: TrackRow.coverOf(touch: touch),
            decoration: BoxDecoration(
              color: colors.fill,
              borderRadius: BorderRadius.circular(
                context.fmpMetrics.radii.thumbnail,
              ),
            ),
          ),
          const SizedBox(width: FmpSpace.s3),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: FmpSpace.s2,
              children: [block(12, width), block(10, width - .3)],
            ),
          ),
        ],
      ),
    );
  }
}
