import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/equalizer.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/one_tab_stop.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁最上面的捷徑（決定 0170）：電腦一排三格、手機兩格，最多 [most] 格；內容寬
/// [_wideFrom] 以上時格子高一點。
///
/// 鍵盤：六格是一個 Tab 停點，方向鍵換一格，再按 Tab 到那一格的播放鈕。
class ShortcutGrid extends StatelessWidget {
  const ShortcutGrid({super.key, required this.tiles, this.layout});

  static const most = 6;
  static const _wideFrom = 1100.0;

  final List<Widget> tiles;

  /// 排在隨心聽旁邊時幾欄、格子要不要高一點（wide）；null 是自己佔整個寬度。
  final ({int columns, bool wide})? layout;

  /// 內容寬 [width]（扣掉分級放大多出來的）時格子高一點。
  static bool wideAt(double width) => width >= _wideFrom;

  @override
  Widget build(BuildContext context) {
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    final columns = layout?.columns ?? (phone ? 2 : 3);
    final gap = phone ? FmpSpace.s2 : FmpSpace.s3;
    final shown = tiles.take(most).toList();
    return LayoutBuilder(
      builder: (context, box) => _TileSize(
        wide:
            layout?.wide ??
            !phone && wideAt(box.maxWidth - InterfaceScale.slackOf(context)),
        child: OneTabStop(
          count: shown.length,
          columns: columns,
          builder: (context, item) => Column(
            spacing: gap,
            children: [
              for (var from = 0; from < shown.length; from += columns)
                Row(
                  spacing: gap,
                  children: [
                    for (var i = from; i < from + columns; i++)
                      Expanded(
                        child: i < shown.length
                            ? item(i, shown[i])
                            : const SizedBox.shrink(),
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

/// [ShortcutGrid] 夠寬，裡面的格子要用大的尺寸。
class _TileSize extends InheritedWidget {
  const _TileSize({required this.wide, required super.child});

  final bool wide;

  static bool wideOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TileSize>()?.wide ?? false;

  @override
  bool updateShouldNotify(_TileSize old) => wide != old.wide;
}

/// 捷徑的一格：封面、名稱，匯入的歌單有新歌時下面寫「新 3 首」。點了進去；滑鼠移上去
/// 或鍵盤停在上面時封面上有播放鈕，手機沒有。正在播的用等化器標示（決定 0172）。
class ShortcutTile extends StatefulWidget {
  const ShortcutTile({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.onOpen,
    required this.onPlay,
    this.now,
    this.newCount = 0,
    this.wrapCover,
  });

  final String title;
  final String? coverUrl;
  final VoidCallback onOpen;
  final VoidCallback onPlay;

  /// 正在播這一份時的狀態。
  final NowState? now;

  /// 匯入的歌單多了幾首還沒看過的；0 不寫。
  final int newCount;

  /// 在封面外面包一層，例如換頁時移動封面的。
  final Widget Function(Widget cover)? wrapCover;

  /// 在 [context] 這個位置的一格多高，封面也是這麼大。
  static double heightOf(BuildContext context) =>
      FormFactor.of(context).widthClass == WidthClass.narrow
      ? 60
      : _TileSize.wideOf(context)
      ? 108
      : 68;

  static const radius = 12.0;

  @override
  State<ShortcutTile> createState() => _ShortcutTileState();
}

class _ShortcutTileState extends State<ShortcutTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final form = FormFactor.of(context);
    final phone = form.widthClass == WidthClass.narrow;
    final touch = form.density == Density.touch;
    final wide = _TileSize.wideOf(context);
    final height = ShortcutTile.heightOf(context);
    final (font, line) = phone
        ? (13.5, 18.0)
        : wide
        ? (15.0, 20.0)
        : (13.0, 18.0);
    final now = widget.now;
    Widget cover = Cover(url: widget.coverUrl, size: height, radius: 0);
    if (widget.wrapCover case final wrap?) cover = wrap(cover);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: ShellButton(
        onTap: widget.onOpen,
        focusRadius: ShortcutTile.radius,
        builder: (context, hovered) {
          final aimed =
              !touch &&
              (hovered ||
                  _focused &&
                      FocusManager.instance.highlightMode ==
                          FocusHighlightMode.traditional);
          return AnimatedContainer(
            duration: FmpMotion.fast,
            height: height,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: hovered && !touch ? colors.fill2 : colors.fill,
              borderRadius: BorderRadius.circular(ShortcutTile.radius),
            ),
            child: Row(
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    cover,
                    _onCover(now, height, wide ? 40 : 32, aimed: aimed),
                  ],
                ),
                const SizedBox(width: FmpSpace.s3),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: FmpSpace.half,
                    children: [
                      Text(
                        widget.title,
                        maxLines: _twoLinesFit(context, line, height) ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: font,
                          height: line / font,
                          fontWeight: now == null
                              ? FontWeight.w600
                              : FontWeight.w700,
                          letterSpacing: 0,
                          color: colors.label,
                        ),
                      ),
                      if (widget.newCount > 0)
                        Text(
                          context.t.home.newSongs(n: widget.newCount),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 12,
                            height: 16 / 12,
                            letterSpacing: 0,
                            color: colors.label2,
                          ).tabular,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: FmpSpace.s2),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 高度固定，還要寫新歌，或系統的字放得很大時，名稱退成一行。
  bool _twoLinesFit(BuildContext context, double line, double height) {
    final scaler = MediaQuery.textScalerOf(context);
    final more = widget.newCount > 0 ? FmpSpace.half + scaler.scale(16) : 0;
    return scaler.scale(2 * line) + more <= height;
  }

  /// 封面上的一層：移上去是播放或暫停，正在播是蓋滿封面的等化器。
  Widget _onCover(
    NowState? now,
    double size,
    double button, {
    required bool aimed,
  }) {
    const white = Color(0xFFFFFFFF);
    const ink = Color(0xFF141616);
    final t = context.t;
    final label = now == NowState.playing
        ? t.nowPlaying.pause
        : t.nowPlaying.play;
    return Stack(
      alignment: Alignment.center,
      children: [
        PreservedFade(
          opacity: now != null && !aimed ? 1 : 0,
          duration: FmpMotion.fast,
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            color: const Color(0x8C000000),
            child: now == NowState.loading
                ? const LoadingRing(size: 18, color: white)
                : now == null
                ? null
                : Theme(
                    data: Theme.of(context).copyWith(
                      extensions: [
                        FmpColors.of(Brightness.dark),
                        context.fmpText,
                        context.fmpMetrics,
                      ],
                    ),
                    child: Equalizer(
                      playing: now == NowState.playing,
                      label: t.queue.nowPlaying,
                    ),
                  ),
          ),
        ),
        PreservedFade(
          opacity: aimed ? 1 : 0,
          duration: FmpMotion.fast,
          child: IgnorePointer(
            ignoring: !aimed,
            // 平常看不到；鍵盤停在這一格時才出現，再按一次 Tab 到它。
            child: ExcludeFocus(
              excluding: !aimed,
              child: ExcludeSemantics(
                excluding: !aimed,
                child: ShellButton(
                  onTap: widget.onPlay,
                  tooltip: label,
                  label: label,
                  focusRadius: 999,
                  pressScale: FmpMotion.iconPressScale,
                  builder: (_, _) => Container(
                    width: button,
                    height: button,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: Color(0xFFF4F5F5),
                      shape: BoxShape.circle,
                    ),
                    child: now == NowState.loading
                        ? const LoadingRing(size: 16, color: ink)
                        : FmpIcon(
                            now == NowState.playing
                                ? FmpIcons.pause
                                : FmpIcons.play,
                            size: 16,
                            color: ink,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
