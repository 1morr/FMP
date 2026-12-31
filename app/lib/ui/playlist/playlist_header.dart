import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/cover_hero.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/player/ambient_colors.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 有色標頭的底（根目錄 `DESIGN.md` 5.2）：從封面取的四個顏色，底色加三個柔邊
/// 色團，不動。還沒取到、沒有封面時是灰的，取到了漸變過去。
class PlaylistField extends ConsumerWidget {
  const PlaylistField({
    super.key,
    required this.coverUrl,
    this.duration = FmpMotion.mid,
    this.child,
  });

  final String? coverUrl;

  /// 換封面時顏色漸變多久。
  final Duration duration;
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover = ref.watch(coverColorsProvider(coverUrl)).value;
    return PreservedTweenBuilder<AmbientColors>(
      value: AmbientColors.of(
        cover ?? neutralCover,
        Theme.of(context).brightness,
      ),
      lerp: AmbientColors.lerp,
      duration: duration,
      builder: (context, colors, child) =>
          CustomPaint(painter: _FieldPainter(colors), child: child),
      child: child,
    );
  }
}

/// 一個色團：中心與半徑是標頭寬高的比例，`end` 是淡到透明的地方。
typedef _Glow = ({Offset at, Size radius, double end});

const _glows = <_Glow>[
  (at: Offset(.96, 0), radius: Size(.70, 1.10), end: .72),
  (at: Offset(.60, 1.10), radius: Size(.60, 1.10), end: .75),
  (at: Offset.zero, radius: Size(.55, .90), end: .72),
];

class _FieldPainter extends CustomPainter {
  _FieldPainter(this.colors);

  final AmbientColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas
      ..save()
      ..clipRect(bounds)
      ..drawRect(bounds, Paint()..color = colors.base);
    // 樣稿先寫的疊在上面。
    for (final (i, glow) in _glows.indexed.toList().reversed) {
      final color = colors.blobs[i];
      canvas
        ..save()
        ..translate(glow.at.dx * size.width, glow.at.dy * size.height)
        ..scale(
          glow.radius.width * size.width,
          glow.radius.height * size.height,
        )
        ..drawCircle(
          Offset.zero,
          1,
          Paint()
            ..shader = ui.Gradient.radial(
              Offset.zero,
              1,
              [color, color.withValues(alpha: 0)],
              [0, glow.end],
            ),
        )
        ..restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FieldPainter old) => old.colors != colors;
}

/// 有色標頭上按鈕的底：深色白 14%、淺色白 50%，移上去再亮一點。
Color _onField(BuildContext context, {bool hovered = false}) =>
    Theme.of(context).brightness == Brightness.dark
    ? Color.fromRGBO(255, 255, 255, hovered ? .22 : .14)
    : Color.fromRGBO(255, 255, 255, hovered ? .70 : .50);

/// 標頭上帶字的膠囊：[primary] 是反白的「播放全部」。[loading] 時圖示換成轉圈。
class PlaylistButton extends StatelessWidget {
  const PlaylistButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.primary = false,
    this.loading = false,
    this.compact = false,
  });

  final String label;
  final FmpIcons icon;

  /// 放不下時只留圖示，字變成說明。
  final bool compact;

  /// null 是停用（38% 透明、點不了）。
  final VoidCallback? onTap;
  final bool primary;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    final ink = primary ? colors.accentInk : colors.label;
    if (compact && !primary && onTap != null) {
      return PlaylistRoundButton(
        icon: icon,
        tooltip: label,
        loading: loading,
        onTap: (_) => onTap!(),
      );
    }
    return ShellButton(
      onTap: onTap,
      focusRadius: 999,
      pressScale: FmpMotion.pressScale,
      builder: (context, hovered) => Opacity(
        opacity: onTap == null ? .38 : 1,
        child: AnimatedContainer(
          duration: FmpMotion.fast,
          height: PlaylistRoundButton.sizeOf(touch: touch),
          padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s4),
          decoration: BoxDecoration(
            color: primary
                ? colors.accentFill
                : _onField(context, hovered: hovered),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: FmpSpace.s2,
            children: [
              if (loading)
                LoadingRing(size: 16, color: ink)
              else
                FmpIcon(icon, size: 16, color: ink),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: touch ? 15.5 : 13,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0,
                    color: ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 標頭上只有圖示的圓鈕。
class PlaylistRoundButton extends StatelessWidget {
  const PlaylistRoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.loading = false,
    this.onPage = false,
    this.size,
  });

  static double sizeOf({required bool touch, bool onPage = false}) => touch
      ? 44
      : onPage
      ? 34
      : 36;

  /// 不在有色的標頭上，在頁面的底上（音樂庫）。
  final bool onPage;

  /// null 是 [sizeOf]。
  final double? size;

  final FmpIcons icon;
  final String tooltip;

  /// 帶著按鈕自己的 context，選單從它長出來。
  final void Function(BuildContext button) onTap;

  /// 正在做這件事：圖示換成轉圈。
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final touch = FormFactor.of(context).density == Density.touch;
    return Builder(
      builder: (context) => ShellButton(
        onTap: () => onTap(context),
        tooltip: tooltip,
        label: tooltip,
        focusRadius: 999,
        pressScale: FmpMotion.iconPressScale,
        builder: (context, hovered) => AnimatedContainer(
          duration: FmpMotion.fast,
          width: size ?? sizeOf(touch: touch, onPage: onPage),
          height: size ?? sizeOf(touch: touch, onPage: onPage),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: onPage
                ? (hovered ? context.fmpColors.fill2 : context.fmpColors.fill)
                : _onField(context, hovered: hovered),
            shape: BoxShape.circle,
          ),
          child: loading
              ? LoadingRing(size: 18, color: context.fmpColors.label)
              : FmpIcon(icon, size: 18, color: context.fmpColors.label),
        ),
      ),
    );
  }
}

/// 「在歌單裡找」：平常是一顆圓鈕，按了才展開成欄位；清空又離開就收回去。在欄位裡按
/// Esc 是清空並離開。[wide] 是手機放在清單上面、撐滿一列的樣子，一直開著。
class PlaylistFindField extends StatefulWidget {
  const PlaylistFindField({
    super.key,
    required this.controller,
    required this.hint,
    required this.clearLabel,
    this.wide = false,
    this.focusNode,
    this.onLeave,
    this.onOpen,
    this.onPage = false,
    this.openWidth = PlaylistFindField.fieldWidth,
  });

  final TextEditingController controller;
  final String hint;
  final String clearLabel;
  final bool wide;
  final FocusNode? focusNode;

  /// [wide] 時按了 Esc：由外面收掉、決定焦點去哪。
  final VoidCallback? onLeave;

  /// 展開成欄位或收回去了；標頭窄時旁邊的按鈕讓位。
  final ValueChanged<bool>? onOpen;

  static const fieldWidth = 180.0;

  /// 展開之後多寬。
  final double openWidth;

  /// 同 [PlaylistRoundButton.onPage]。
  final bool onPage;

  @override
  State<PlaylistFindField> createState() => _PlaylistFindFieldState();
}

class _PlaylistFindFieldState extends State<PlaylistFindField> {
  late final _own = widget.focusNode == null ? FocusNode() : null;
  FocusNode get _focus => widget.focusNode ?? _own!;

  /// 按開了；焦點離開就不算。
  bool _opened = false;

  /// 收著時的圓鈕。
  final _button = FocusNode(
    debugLabel: 'find button',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    _focus.addListener(_changed);
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    _focus.removeListener(_changed);
    widget.controller.removeListener(_changed);
    _own?.dispose();
    _button.dispose();
    super.dispose();
  }

  bool _told = false;

  void _changed() {
    setState(() {
      if (!_focus.hasFocus) _opened = false;
    });
    _tell();
  }

  bool get _isOpen =>
      _opened || _focus.hasFocus || widget.controller.text.isNotEmpty;

  void _tell() {
    if (_told == _isOpen) return;
    _told = _isOpen;
    widget.onOpen?.call(_told);
  }

  void _open() {
    setState(() => _opened = true);
    _tell();
    _focus.requestFocus();
  }

  void _leave() {
    widget.controller.clear();
    if (widget.onLeave case final leave?) return leave();
    _focus.unfocus();
    // 收回成圓鈕之後焦點停在它上面，Tab 從這裡接著走。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _button.traversalDescendants.firstOrNull?.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    final size = PlaylistRoundButton.sizeOf(
      touch: touch,
      onPage: widget.onPage,
    );
    final open = widget.wide || _isOpen;
    final field = TextField(
      controller: widget.controller,
      focusNode: _focus,
      textInputAction: TextInputAction.search,
      style: TextStyle(fontSize: touch ? 16 : 13, color: colors.label),
      cursorColor: colors.accent,
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        isCollapsed: true,
        border: InputBorder.none,
        prefixIcon: SizedBox(height: size),
        prefixIconConstraints: const BoxConstraints(),
        hintText: widget.hint,
        hintStyle: TextStyle(fontSize: touch ? 16 : 13, color: colors.label2),
      ),
    );
    final glyph = SizedBox.square(
      dimension: size,
      child: Center(
        child: FmpIcon(FmpIcons.search, size: 18, color: colors.label),
      ),
    );
    final bar = AnimatedContainer(
      duration: FmpMotion.reduced(context) ? Duration.zero : FmpMotion.mid,
      curve: FmpMotion.morphCurve,
      width: widget.wide
          ? null
          : open
          ? widget.openWidth
          : size,
      height: size,
      // 收著時不裁，焦點外框在圓鈕外面。
      clipBehavior: open ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        color: widget.wide || widget.onPage ? colors.fill : _onField(context),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Stack(
        children: [
          if (open) ...[
            Positioned.fill(
              left: size - FmpSpace.s1,
              right: widget.controller.text.isEmpty ? FmpSpace.s2 : size,
              child: field,
            ),
            IgnorePointer(child: glyph),
          ] else
            Focus.withExternalFocusNode(
              focusNode: _button,
              includeSemantics: false,
              child: ShellButton(
                onTap: _open,
                tooltip: widget.hint,
                label: widget.hint,
                focusRadius: 999,
                builder: (_, _) => glyph,
              ),
            ),
          if (widget.controller.text.isNotEmpty)
            Positioned(
              right: 0,
              child: PlainIconButton(
                icon: FmpIcons.close,
                tooltip: widget.clearLabel,
                size: size,
                focusable: true,
                onTap: () {
                  widget.controller.clear();
                  _focus.requestFocus();
                },
              ),
            ),
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: {
        // 焦點在欄位或清除鈕上。
        if (open) const SingleActivator(LogicalKeyboardKey.escape): _leave,
      },
      child: bar,
    );
  }
}

/// 標頭的大封面；[heroTag] 讓它從卡片移過來。
class PlaylistCover extends StatelessWidget {
  const PlaylistCover({
    super.key,
    required this.url,
    required this.previewUrl,
    required this.size,
    required this.heroTag,
  });

  final String? url;

  /// 較小的那張，大的還沒載入時先墊著。
  final String? previewUrl;
  final double size;
  final Object heroTag;

  @override
  Widget build(BuildContext context) {
    final cover = url == null
        ? Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _onField(context),
              borderRadius: BorderRadius.circular(
                context.fmpMetrics.radii.coverLarge,
              ),
            ),
            child: FmpIcon(
              FmpIcons.library,
              size: 64,
              color: context.fmpColors.label3,
            ),
          )
        // 陰影跟著封面一起移動，不留在原地。
        : DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(
                context.fmpMetrics.radii.coverLarge,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x80000000),
                  blurRadius: 30,
                  spreadRadius: -8,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            child: Cover(
              url: url,
              previewUrl: previewUrl,
              size: size,
              radius: context.fmpMetrics.radii.coverLarge,
              // 整張榜的頁面上換一張榜。
              crossFade: true,
            ),
          );
    return CoverHero(tag: heroTag, child: cover);
  }
}
