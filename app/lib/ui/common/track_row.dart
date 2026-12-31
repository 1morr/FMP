import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/window_chrome.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/cover_hero.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/format.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/search/parts.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/part_badge.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/common/table_focus.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 每一頁共用的一列（根目錄 `DESIGN.md` 第 10 節）：封面、曲名、作者、時長，
/// 排行榜前面加名次。點一下就播，是目前這首就暫停或繼續（決定 0141）；按住 ⌘
/// 或 ⇧ 點是選取（[onSelect]）。
///
/// 滑鼠移上去封面變成播放鈕、時長換成 [actions]，位置先留好；觸控沒有滑過，
/// 右邊是一顆一直看得到的 ⋮。右鍵與 ⋮ 開 [onMenu]。列夠寬（[wideFrom]）時作者
/// 自己一欄，曲名和時長之間才不會空一大塊（決定 0143）。
class TrackRow extends ConsumerStatefulWidget {
  const TrackRow({
    super.key,
    required this.track,
    this.onPlay,
    this.onMenu,
    this.onSelect,
    this.onTap,
    this.selected = false,
    this.checked = false,
    this.focused = false,
    this.focusInset = false,
    this.selectedRow,
    this.rank,
    this.dim = false,
    this.placeInQueue = false,
    this.actions = const [],
    this.leading,
    this.trailing,
    this.height = height66,
    this.titleLines = 2,
    this.inset = FmpSpace.s2,
    this.showDuration = true,
    this.coverTag,
    this.hoverColor,
    this.authorColumnFrom = wideFrom,
    this.showAccess = false,
  });

  /// 桌面的列高：一般、排行榜；手機的列高。
  static const height66 = 66.0;
  static const chartHeight = 62.0;
  static const touchHeight = 76.0;

  static const wideFrom = 760.0;

  static double coverOf({required bool touch}) => touch ? 48 : 40;

  /// 曲名一行加作者那一行要多高。
  static double leastHeightOf(BuildContext context, {required bool touch}) =>
      _heightOf(context, titleLines: 1, touch: touch);

  static double _heightOf(
    BuildContext context, {
    required int titleLines,
    required bool touch,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    // 排版時每一行的高進位到整數。
    double line(double font, double height) =>
        (scaler.scale(font) * height / font - .01).ceilToDouble();
    final (title, author) = touch
        ? (line(15.5, 20), line(13, 17))
        : (line(13, 17), line(12, 16));
    return titleLines * title + FmpSpace.half + author;
  }

  /// 排行榜名次那一欄的寬。
  static const rankWidth = 28.0;

  final Track track;

  /// 不是目前這首時點下去做什麼；null 是臨時播放。
  final Future<void> Function()? onPlay;

  /// 右鍵或 ⋮，帶選單的位置（全域座標）；null 是這首歌的「更多」
  /// （[showTrackActions]）。
  final void Function(Offset at)? onMenu;

  /// 按住 ⌘ 或 ⇧ 點；null 時照一般的點。
  final void Function({required bool toggle, required bool range})? onSelect;

  /// 點下去不是播，例如正在選好幾首。
  final VoidCallback? onTap;

  final bool selected;

  /// 選了好幾列，這是其中一列：封面換成打勾。
  final bool checked;

  /// 清單有鍵盤焦點、這列是選取的那列（`table_focus.dart`）。
  final bool focused;

  /// 外框畫在列裡面，給和清單一樣寬的列（[FocusableTableRow.inset]）。
  final bool focusInset;
  final SelectedRow? selectedRow;

  final int? rank;

  /// 播過的：50% 透明。
  final bool dim;

  /// 這一列是佇列裡的一個位置，不是一首歌：正在播的是另一個位置，曲目相同也
  /// 不標成正在播，點了一律 [onPlay]。
  final bool placeInQueue;

  /// 滑鼠移上去時在右邊的按鈕，每顆 [actionSize] 寬。
  final List<Widget> actions;
  static const actionSize = 28.0;

  /// 封面前面的，例如選好幾首時的圓圈。
  final Widget? leading;

  /// 最右邊一直看得到的；觸控時代替 ⋮。
  final Widget? trailing;

  final double height;
  final int titleLines;

  /// 列底離內容多遠。
  final double inset;

  /// 首頁的榜卡窄，不寫時長。
  final bool showDuration;

  /// 打開這一列所在的榜時，封面移到那一頁（[CoverHero]）。
  final Object? coverTag;

  /// 滑鼠移上去的底色；在卡片上的列用半透明的，沒給是頁面上的那一種。
  final Color? hoverColor;

  /// 列寬到多少作者才自己一欄。
  final double authorColumnFrom;

  /// 現在無法播放的（[Track.access]）在作者後面標原因；音源不給聽的，歌名也用次要字色。
  final bool showAccess;

  @override
  ConsumerState<TrackRow> createState() => _TrackRowState();
}

class _TrackRowState extends ConsumerState<TrackRow> {
  bool _hovered = false;

  Future<void> _play() async {
    final row = widget;
    if (row.onTap case final tap?) return tap();
    if (row.placeInQueue) return row.onPlay!();
    return tapTrack(context, ref, row.track, play: row.onPlay);
  }

  void _tap() {
    final toggle = WindowChrome.commandKeyPressed;
    final range = HardwareKeyboard.instance.isShiftPressed;
    if (widget.onSelect case final select? when toggle || range) {
      select(toggle: toggle, range: range);
    } else {
      unawaited(_play());
    }
  }

  void _menu(Offset at) {
    if (widget.onMenu case final menu?) return menu(at);
    unawaited(showTrackActions(context, ref, [widget.track], at: at));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    final now = widget.placeInQueue
        ? null
        : ref.watch(nowStateFor(widget.track.ref));
    final hover = widget.hoverColor ?? colors.cellHover;
    final decorated = AnimatedContainer(
      duration: FmpMotion.fast,
      padding: EdgeInsets.only(
        left: widget.inset,
        right: touch ? 0 : widget.inset,
      ),
      decoration: BoxDecoration(
        color: widget.selected
            ? colors.accentSoft
            : hover.withValues(alpha: _hovered && !touch ? hover.a : 0),
        borderRadius: BorderRadius.circular(10),
      ),
      child: LayoutBuilder(
        builder: (context, box) => Opacity(
          opacity: widget.dim ? .5 : 1,
          child: _content(context, now, box.maxWidth, touch: touch),
        ),
      ),
    );
    // 高度不放進會動的那一層：系統的字變大時要馬上跟上。
    final row = SizedBox(height: widget.height, child: decorated);
    if (touch) {
      return ShellButton(
        onTap: () => unawaited(_play()),
        focusRadius: 10,
        focusInset: true,
        builder: (_, _) => row,
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 螢幕閱讀器的點擊在 [FocusableTableRow]。
        excludeFromSemantics: true,
        onTap: _tap,
        onSecondaryTapUp: (details) => _menu(details.globalPosition),
        child: FocusableTableRow(
          focused: widget.focused,
          inset: widget.focusInset,
          radius: 10,
          selectedRow: widget.selectedRow,
          onActivate: () => unawaited(_play()),
          child: row,
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    NowState? now,
    double width, {
    required bool touch,
  }) {
    final colors = context.fmpColors;
    final track = widget.track;
    final wide = !touch && width >= widget.authorColumnFrom;
    final small = TextStyle(
      fontSize: touch ? 13 : 12,
      height: touch ? 17 / 13 : 16 / 12,
      letterSpacing: 0,
      color: colors.label2,
    ).tabular;
    final locked = widget.showAccess && now == null ? track.access : null;
    final title = Text(
      track.title,
      maxLines: wide || !_twoLinesFit(context, touch: touch)
          ? 1
          : widget.titleLines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: touch ? 15.5 : 13,
        height: touch ? 20 / 15.5 : 17 / 13,
        letterSpacing: 0,
        fontWeight: now != null
            ? FontWeight.w700
            : touch
            ? FontWeight.w400
            : FontWeight.w500,
        color: locked == TrackAccess.unavailable ? colors.label2 : colors.label,
      ),
    );
    final author = Row(
      children: [
        SourceMarkIcon(pluginId: track.ref.pluginId, size: 13),
        const SizedBox(width: FmpSpace.s1),
        Flexible(
          child: Text(
            track.author,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
        ),
        // 徽章放第二行、作者後面，不佔標題（根目錄 `DESIGN.md` 第 4 節）。
        if (hasParts(
          track,
          ref.watch(pluginManifestProvider(track.ref.pluginId)),
        )) ...[
          const SizedBox(width: FmpSpace.s2),
          PartBadge(count: track.partCount!),
        ],
        if (locked != null) ...[
          const SizedBox(width: FmpSpace.s2),
          AccessBadge(
            locked,
            source:
                ref.watch(pluginManifestProvider(track.ref.pluginId))?.name ??
                '',
          ),
        ],
      ],
    );
    return Row(
      children: [
        if (widget.rank case final rank?)
          SizedBox(
            width: TrackRow.rankWidth,
            child: Text(
              '$rank',
              maxLines: 1,
              style: small.copyWith(fontSize: 13, color: colors.label3),
            ),
          ),
        if (widget.leading case final leading?) ...[
          leading,
          const SizedBox(width: FmpSpace.s3),
        ],
        _cover(context, now, touch: touch),
        const SizedBox(width: FmpSpace.s3),
        if (wide) ...[
          Expanded(flex: 5, child: title),
          const SizedBox(width: FmpSpace.s6),
          Expanded(flex: 3, child: author),
        ] else
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title,
                const SizedBox(height: FmpSpace.half),
                author,
              ],
            ),
          ),
        const SizedBox(width: FmpSpace.s3),
        _trailing(context, small, wide: wide, touch: touch),
        if (!touch) ?widget.trailing,
      ],
    );
  }

  /// 列高固定，系統的字放得很大時兩行曲名放不下，退成一行。
  bool _twoLinesFit(BuildContext context, {required bool touch}) =>
      TrackRow._heightOf(context, titleLines: 2, touch: touch) <= widget.height;

  /// 封面；滑過、目前這首蓋一層暗與符號。
  Widget _cover(BuildContext context, NowState? now, {required bool touch}) {
    const white = Color(0xFFFFFFFF);
    final size = TrackRow.coverOf(touch: touch);
    final radius = context.fmpMetrics.radii.thumbnail;
    final hovered = _hovered && !touch;
    final Widget glyph = switch (now) {
      NowState.loading => const LoadingRing(size: 18, color: white),
      NowState.playing || NowState.paused when !hovered => _OnDark(
        child: Equalizer(
          playing: now == NowState.playing,
          label: context.t.queue.nowPlaying,
        ),
      ),
      NowState.playing => const FmpIcon(FmpIcons.pause, size: 18, color: white),
      _ => const FmpIcon(FmpIcons.play, size: 18, color: white),
    };
    final cover = Cover(url: widget.track.coverUrl, size: size, radius: radius);
    return Stack(
      alignment: Alignment.center,
      children: [
        if (widget.coverTag case final tag?)
          CoverHero(tag: tag, child: cover)
        else
          cover,
        PreservedFade(
          opacity: hovered || now != null ? 1 : 0,
          duration: FmpMotion.fast,
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0x8C000000),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: glyph,
          ),
        ),
        PreservedFade(
          opacity: widget.checked ? 1 : 0,
          duration: FmpMotion.fast,
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.fmpColors.accentFill,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: FmpIcon(
              FmpIcons.check,
              size: 18,
              color: context.fmpColors.accentInk,
            ),
          ),
        ),
      ],
    );
  }

  Widget _trailing(
    BuildContext context,
    TextStyle style, {
    required bool wide,
    required bool touch,
  }) {
    final duration = widget.track.duration;
    final time = Text(
      duration == null || !widget.showDuration ? '' : formatDuration(duration),
      style: style,
    );
    if (touch) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          time,
          if (widget.trailing case final trailing?)
            trailing
          else
            Builder(
              builder: (context) => PlainIconButton(
                icon: FmpIcons.more,
                tooltip: context.t.queue.more,
                size: 44,
                focusable: true,
                onTap: () {
                  final box = context.findRenderObject()! as RenderBox;
                  _menu(box.localToGlobal(box.size.bottomRight(Offset.zero)));
                },
              ),
            ),
        ],
      );
    }
    final swap = _hovered && widget.actions.isNotEmpty;
    return ConstrainedBox(
      constraints: BoxConstraints(
        // 按鈕比時長寬時先留好，滑過去作者那一欄不會動。
        minWidth: math.max(
          wide ? 64 : 0,
          widget.actions.length * TrackRow.actionSize,
        ),
      ),
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          PreservedFade(
            opacity: swap ? 0 : 1,
            duration: FmpMotion.fast,
            child: time,
          ),
          if (swap)
            Row(mainAxisSize: MainAxisSize.min, children: widget.actions),
        ],
      ),
    );
  }
}

/// 封面的暗層上用深色主題的顏色，不管現在是哪個主題。
class _OnDark extends StatelessWidget {
  const _OnDark({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      extensions: [
        FmpColors.of(Brightness.dark),
        context.fmpText,
        context.fmpMetrics,
      ],
    ),
    child: child,
  );
}
