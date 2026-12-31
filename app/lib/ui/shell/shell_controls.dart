import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/glass/glass_flex.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/focus_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:material_ui/material_ui.dart';

/// 外殼裡可點的一塊：滑鼠移上去時 [builder] 拿到 hover，鍵盤與螢幕閱讀器
/// 當成按鈕。
class ShellButton extends StatefulWidget {
  const ShellButton({
    super.key,
    required this.onTap,
    required this.builder,
    this.onLongPress,
    this.label,
    this.tapHint,
    this.selected = false,
    this.toggled,
    this.tooltip,
    this.focusRadius,
    this.focusInset = false,
    this.hitPadding,
    this.pressScale,
  });

  /// null 時停用：點不了，螢幕閱讀器讀成停用；外觀由 [builder] 自己畫。
  final VoidCallback? onTap;
  final Widget Function(BuildContext context, bool hovered) builder;

  /// 觸控長按（例如搜尋結果進入多選）；鍵盤沒有對應。
  final VoidCallback? onLongPress;

  /// 給螢幕閱讀器的名字；看得到的文字已經夠時留 null。
  final String? label;

  /// 螢幕閱讀器說點了會怎樣（例如「打開播放頁」）；和點擊在同一個節點上。
  final String? tapHint;
  final bool selected;

  /// 開關鈕現在開著沒有，螢幕閱讀器和名字一起讀；null 是一般按鈕。
  final bool? toggled;

  /// 只有圖示時給滑鼠 hover 與長按看的說明。
  final String? tooltip;

  /// 給了就能用鍵盤選到：Tab 移過來時畫焦點外框（[FocusRing]，圓角是這個
  /// 值；圓形與膠囊給 999），Enter 按下（Space 在 App 裡是播放／暫停，見
  /// `PlaybackShortcuts`，不按按鈕；對話框與選單裡照常按，見
  /// [buttonShortcuts]）。null 時鍵盤選不到。
  final double? focusRadius;

  /// 外框畫在框裡面（[FocusRing.inset]），滿版的列表列用。
  final bool focusInset;

  /// 看得到的部分四周補的透明點擊區（`DESIGN.md`〈無障礙〉：觸控 44、滑鼠
  /// 28）：點得到、螢幕閱讀器的框也包含它，焦點外框仍畫在看得到的部分外面。
  final EdgeInsets? hitPadding;

  /// 按下時看得到的部分縮到這個比例（圖示鈕 [FmpMotion.iconPressScale]，
  /// `DESIGN.md`〈狀態變化對照〉的按下）；null 時不縮。
  final double? pressScale;

  @override
  State<ShellButton> createState() => _ShellButtonState();
}

class _ShellButtonState extends State<ShellButton> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _press(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  /// 外框只畫在焦點真的在這顆的時候：裡面還有可聚焦的按鈕（例如迷你播放器
  /// 的播放鈕）時，焦點移進去外層就不畫。
  late final _focus = FocusNode(debugLabel: 'ShellButton')
    ..addListener(() {
      if (mounted) setState(() {});
    });

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    Widget child = widget.builder(context, _hovered);
    if (widget.focusRadius case final radius?) {
      child = FocusRing(
        visible: _focused && enabled && _focus.hasPrimaryFocus,
        radius: radius,
        inset: widget.focusInset,
        child: child,
      );
    }
    if (widget.pressScale case final scale?) {
      child = PressScale(
        pressed: _pressed && enabled,
        scale: scale,
        child: child,
      );
    }
    if (widget.hitPadding case final padding?) {
      child = Padding(padding: padding, child: child);
    }
    if (widget.pressScale != null) {
      // 按下就縮，不等點擊判定；補出來的點擊區也算。
      child = Listener(
        onPointerDown: (_) => _press(true),
        onPointerUp: (_) => _press(false),
        onPointerCancel: (_) => _press(false),
        child: child,
      );
    }
    child = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: child,
    );
    if (widget.focusRadius != null) {
      child = FocusableActionDetector(
        focusNode: _focus,
        shortcuts: buttonShortcuts(context),
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowHoverHighlight: (value) => setState(() => _hovered = value),
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onTap?.call(),
          ),
        },
        child: child,
      );
    } else {
      child = MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: child,
      );
    }
    // 自成一個節點：直接放在外殼的 Stack 裡時（搜尋圓鈕），不然
    // 名字與點擊會併進外層整個畫面的節點，螢幕閱讀器的框蓋住全螢幕。
    child = Semantics(
      container: true,
      button: true,
      enabled: enabled,
      onTapHint: widget.tapHint,
      selected: widget.selected,
      toggled: widget.toggled,
      label: widget.label,
      child: child,
    );
    if (widget.tooltip case final tooltip?) {
      child = Tooltip(message: tooltip, child: child);
    }
    return child;
  }
}

/// 頂列的玻璃圓鈕（`FMP.gbtn`）：觸控 44、滑鼠 34。[onTap] 為 null 時停用
/// （40% 透明、點不了）。
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.touch,
    this.variant = GlassVariant.regular,
    this.on,
  });

  final FmpIcons icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool touch;

  /// 播放頁的色場上用清玻璃。
  final GlassVariant variant;

  /// 開關鈕：開著時有底色。null 是一般按鈕。
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final side = touch ? 44.0 : 34.0;
    final glyph = FmpIcon(icon, size: touch ? 20 : 17);
    return ShellButton(
      onTap: onTap,
      tooltip: tooltip,
      label: tooltip,
      toggled: on,
      focusRadius: 999,
      builder: (context, _) {
        final glass = Glass(
          variant: variant,
          child: Builder(
            builder: (context) => AnimatedContainer(
              duration: FmpMotion.fast,
              width: side,
              height: side,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: context.fmpColors.glassPress.withValues(
                  alpha: on ?? false ? context.fmpColors.glassPress.a : 0,
                ),
                shape: BoxShape.circle,
              ),
              child: glyph,
            ),
          ),
        );
        return Opacity(
          opacity: onTap == null ? .4 : 1,
          child: onTap == null ? glass : GlassFlex(child: glass),
        );
      },
    );
  }
}

/// 實心面上的圖示鈕（`.ibtn`）：hover 時填色。[focusable] 時鍵盤選得到、畫
/// 焦點外框（[ShellButton.focusRadius]）。[onTap] 為 null 時停用（40% 透明）。
class PlainIconButton extends StatelessWidget {
  const PlainIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.size,
    this.focusable = false,
  });

  final FmpIcons icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  final bool focusable;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    return ShellButton(
      onTap: onTap,
      tooltip: tooltip,
      label: tooltip,
      focusRadius: focusable ? 999 : null,
      pressScale: FmpMotion.iconPressScale,
      builder: (context, hovered) => AnimatedContainer(
        duration: FmpMotion.fast,
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: hovered ? colors.fill : null,
          borderRadius: BorderRadius.circular(size / 2),
        ),
        alignment: Alignment.center,
        child: Opacity(
          opacity: onTap == null ? .4 : 1,
          child: FmpIcon(icon, size: 18, color: colors.label),
        ),
      ),
    );
  }
}

/// 打開的一頁左上角的返回鈕：觸控 44、滑鼠 34。底下可能是歌單的有色標頭，也可能是
/// 捲過去的內容，所以是半透明的白。
class BackRoundButton extends StatelessWidget {
  const BackRoundButton({
    super.key,
    required this.tooltip,
    required this.onTap,
  });

  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final touch = FormFactor.of(context).density == Density.touch;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.fmpColors;
    return ShellButton(
      onTap: onTap,
      tooltip: tooltip,
      label: tooltip,
      focusRadius: 999,
      pressScale: FmpMotion.iconPressScale,
      builder: (context, hovered) => AnimatedContainer(
        duration: FmpMotion.fast,
        width: touch ? 44 : 34,
        height: touch ? 44 : 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: dark
              ? Color.fromRGBO(255, 255, 255, hovered ? .22 : .14)
              : Color.alphaBlend(
                  hovered ? colors.fill2 : colors.fill,
                  const Color(0xB3FFFFFF),
                ),
          shape: BoxShape.circle,
        ),
        child: RotatedBox(
          quarterTurns: 2,
          child: FmpIcon(FmpIcons.chevR, size: 18, color: colors.label),
        ),
      ),
    );
  }
}

/// 頁面要外殼藏起手機的 dock（導覽、搜尋欄與迷你播放器），讓位給頁面自己
/// 的浮動動作列（搜尋結果多選時，`docs/design/search.html`〈更多與多選〉）。
final dockHiddenProvider = NotifierProvider<DockHidden, bool>(DockHidden.new);

class DockHidden extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool hidden) {
    // 頁面卸載時才還 dock，整個 App 也可能正好一起收掉。
    if (ref.mounted) state = hidden;
  }
}
