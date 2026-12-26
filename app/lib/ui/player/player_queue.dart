import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/format.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/now_playing/play_modes.dart';
import 'package:fmp/ui/queue/queue_rows.dart';
import 'package:material_ui/material_ui.dart';

/// 播放頁的佇列：列接下來的曲目（佇列目前那首之後的，臨時播放時是要回去的那首
/// 之後的），順序和佇列頁一樣，可以拖動排序，點一首從它開始播；隨機與循環的
/// 文字切換鈕在標題列。移除、清空與播過的在佇列頁。[column] 是兩欄的右欄：
/// 最上面多一列正在播放的；手機與平板直向左右滑的那一頁沒有，它在上面的小卡。
/// [touch] 是觸控的列（72 高、封面 48），否則是滑鼠的（至少 50、封面 36）。
class PlayerQueue extends ConsumerWidget {
  const PlayerQueue({super.key, required this.column, required this.touch});

  final bool column;
  final bool touch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final colors = context.fmpColors;
    final queue = ref.watch(queueProvider);
    final controller = ref.read(queueProvider.notifier);
    final current = queue.currentIndex;
    // 沒有目前那首時（臨時播放回不去）剩下的都算播過。
    final base = current == null ? queue.entries.length : current + 1;
    final upcoming = queue.entries.sublist(base);
    final title = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
      color: colors.label,
    );
    final count = column
        ? current == null
              ? null
              : t.player.position(
                  number: current + 1,
                  total: queue.entries.length,
                )
        : t.queue.tracks(count: upcoming.length);
    final header = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: column
                ? const EdgeInsets.symmetric(horizontal: 10)
                : const EdgeInsets.only(left: 24, right: 20),
            child: Row(
              children: [
                Text(column ? t.player.queue : t.queue.upNext, style: title),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    count ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: title
                        .copyWith(
                          fontWeight: FontWeight.w500,
                          color: colors.label2,
                        )
                        .tabular,
                  ),
                ),
                const PlayModeToggles(glass: false),
              ],
            ),
          ),
        ),
        if (column)
          if (ref.watch(temporaryPlayProvider)?.track ?? queue.current?.track
              case final playing?)
            _Row(track: playing, touch: touch, playing: true),
      ],
    );
    // 觸控的列一樣高，放大字體時跟著長高；滑鼠的列依標題一行或兩行。
    final rowHeight = math.max(
      72.0,
      13 + MediaQuery.textScalerOf(context).scale(59),
    );
    return ShaderMask(
      // 捲到底邊的列淡出，不在畫面中間硬切。
      shaderCallback: (rect) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [math.max(0, 1 - 60 / rect.height), 1],
        colors: const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: header),
          if (upcoming.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(column ? 10 : 24, 12, 12, 12),
                child: Text(
                  t.player.nothingNext,
                  style: TextStyle(
                    fontSize: touch ? 14 : 12,
                    letterSpacing: 0,
                    color: colors.label2,
                  ),
                ),
              ),
            )
          else
            SliverReorderableList(
              itemCount: upcoming.length,
              itemExtent: touch ? rowHeight : null,
              proxyDecorator: (child, index, animation) =>
                  queueLift(context, child),
              onReorderItem: (from, to) {
                if (from != to) controller.move(base + from, base + to);
              },
              itemBuilder: (context, i) => _Row(
                key: ValueKey(upcoming[i].id),
                track: upcoming[i].track,
                touch: touch,
                index: i,
                inset: !column,
                onTap: () => controller.playAt(base + i),
              ),
            ),
          // 最後一首要能捲到淡出的上面。
          const SliverToBoxAdapter(child: SizedBox(height: 60)),
        ],
      ),
    );
  }
}

/// 一首：封面、曲名（最多兩行）、音源符號與作者、時長、拖動把手。[playing] 是
/// 正在播放的那列：填色底、曲名粗體、前面有等化器，不能拖。
class _Row extends StatefulWidget {
  const _Row({
    super.key,
    required this.track,
    required this.touch,
    this.index,
    this.playing = false,
    this.inset = false,
    this.onTap,
  });

  final Track track;
  final bool touch;

  /// 在可拖動的列表裡的位置；正在播放那列是 null。
  final int? index;
  final bool playing;

  /// 左右滑那一頁的列：貼齊畫面兩側，沒有圓角。
  final bool inset;
  final VoidCallback? onTap;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final colors = context.fmpColors;
    final touch = widget.touch;
    final track = widget.track;
    final index = widget.index;
    final cover = touch ? 48.0 : 36.0;
    final t1 = TextStyle(
      fontSize: touch ? 15.5 : 13,
      height: touch ? 20 / 15.5 : 17 / 13,
      letterSpacing: 0,
      fontWeight: widget.playing
          ? FontWeight.w700
          : touch
          ? FontWeight.w400
          : FontWeight.w500,
      color: colors.label,
    );
    final t2 = TextStyle(
      fontSize: touch ? 13 : 12,
      height: touch ? 17 / 13 : 16 / 12,
      letterSpacing: 0,
      color: colors.label2,
    );
    Widget row = Row(
      children: [
        Cover(
          url: track.coverUrl,
          size: cover,
          radius: touch ? 7 : context.fmpMetrics.radii.thumbnail,
        ),
        SizedBox(width: touch ? 12 : 10),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (widget.playing) ...[
                    Consumer(
                      builder: (context, ref, _) => Equalizer(
                        playing: ref.watch(
                          playbackProvider.select(
                            (state) => state?.playing ?? false,
                          ),
                        ),
                        label: t.queue.nowPlaying,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      track.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: t1,
                    ),
                  ),
                ],
              ),
              SizedBox(height: touch ? 2 : 1),
              Row(
                children: [
                  SourceMarkIcon(
                    pluginId: track.ref.pluginId,
                    size: touch ? 15 : 14,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      track.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t2,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (track.duration case final duration?) ...[
          SizedBox(width: touch ? 12 : 10),
          Text(formatDuration(duration), style: t2.copyWith(height: 1).tabular),
        ],
        // 把手一直在，觸控螢幕沒有滑過可以叫它出來；滑鼠移到那一列時變清楚。
        // 正在播放的那列不能拖，桌面留著位置讓時長對齊。
        if (index != null)
          QueueDragHandle(
            flatIndex: index,
            width: touch ? 36 : 30,
            iconSize: touch ? 20 : 16,
            color: touch
                ? colors.label3
                : _hovered
                ? colors.label2
                : colors.label4,
          )
        else if (!touch)
          const SizedBox(width: 30),
      ],
    );
    if (index != null && touch) {
      row = ReorderableDelayedDragStartListener(index: index, child: row);
    }
    final background = widget.playing
        ? colors.fill
        : _hovered && !touch
        ? colors.cellHover
        : null;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      child: Semantics(
        button: widget.onTap != null,
        label: widget.onTap == null ? null : t.queue.playFromHere,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: touch ? 72 : 50),
            // 標題兩行時上下也留一點。
            padding: widget.inset
                ? const EdgeInsets.only(left: 24, right: 14)
                : const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: background,
              borderRadius: widget.inset ? null : BorderRadius.circular(9),
            ),
            child: row,
          ),
        ),
      ),
    );
  }
}
