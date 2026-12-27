import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 設定頁兩種密度的尺寸：觸控（手機、平板）與滑鼠。字級照根目錄 `DESIGN.md`
/// 第 3 節。
class SettingsStyle {
  const SettingsStyle._({
    required this.touch,
    required this.sectionGap,
    required this.headGap,
    required this.head,
    required this.rowHeight,
    required this.groupRadius,
    required this.title,
    required this.detail,
    required this.tileGap,
  });

  static SettingsStyle of({required bool touch}) => touch ? _touch : _mouse;

  static const _touch = SettingsStyle._(
    touch: true,
    sectionGap: 26,
    headGap: 8,
    head: TextStyle(
      fontSize: 20,
      height: 25 / 20,
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
    ),
    rowHeight: 48,
    groupRadius: 16,
    title: TextStyle(fontSize: 15.5, height: 20 / 15.5, letterSpacing: 0),
    detail: TextStyle(fontSize: 13, height: 17 / 13, letterSpacing: 0),
    tileGap: 12,
  );

  static const _mouse = SettingsStyle._(
    touch: false,
    sectionGap: 30,
    headGap: 10,
    head: TextStyle(
      fontSize: 15,
      height: 20 / 15,
      fontWeight: FontWeight.w700,
      letterSpacing: 0,
    ),
    rowHeight: 40,
    groupRadius: 12,
    title: TextStyle(fontSize: 13, height: 17 / 13, letterSpacing: 0),
    detail: TextStyle(fontSize: 12, height: 16 / 12, letterSpacing: 0),
    tileGap: 16,
  );

  final bool touch;

  /// 區塊標題上方與下方。
  final double sectionGap;
  final double headGap;
  final TextStyle head;

  /// 一列至少多高；群組上下再各加 [SettingsGroup.inset]。
  final double rowHeight;
  final double groupRadius;
  final TextStyle title;
  final TextStyle detail;

  /// 並排的選項之間。
  final double tileGap;
}

/// 一個區塊：標題加 [children]（彼此隔 16）。[twoColumns] 時標題在左欄、
/// 內容在右欄。
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    required this.style,
    required this.twoColumns,
    required this.children,
  });

  final String title;
  final SettingsStyle style;
  final bool twoColumns;
  final List<Widget> children;

  /// 內容區至少這麼寬才分兩欄。
  static const twoColumnWidth = 840.0;
  static const _headWidth = 176.0;
  static const _headGap = 24.0;
  static const _maxContentWidth = 768.0;

  /// 兩欄加起來最寬：整頁用這個寬度置中，左右才會一樣空。
  static const maxWidth = _headWidth + _headGap + _maxContentWidth;

  @override
  Widget build(BuildContext context) {
    final head = Semantics(
      header: true,
      child: Text(
        title,
        style: style.head.copyWith(color: context.fmpColors.label),
      ),
    );
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _maxContentWidth),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) const SizedBox(height: 16),
            child,
          ],
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(top: style.sectionGap),
      child: twoColumns
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: _headWidth, child: head),
                const SizedBox(width: _headGap),
                Expanded(
                  child: Align(alignment: Alignment.topLeft, child: content),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                head,
                SizedBox(height: style.headGap),
                content,
              ],
            ),
    );
  }
}

/// 幾列放在同一塊底上；底色已經把它們分開，列之間不畫線。
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.style, required this.children});

  final SettingsStyle style;
  final List<Widget> children;

  /// 列離群組邊緣：hover 底和焦點外框（畫在列外 4 以內）放得下。
  static const inset = 4.0;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.fmpColors.group,
      borderRadius: BorderRadius.circular(style.groupRadius),
    ),
    child: Padding(
      padding: const EdgeInsets.all(inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

/// 群組裡的一列：標題、選用的一行說明、目前的值與上下箭頭；整列可點，點了
/// 就地彈出選單。
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.style,
    required this.title,
    required this.value,
    required this.onTap,
    this.icon,
    this.detail,
  });

  final SettingsStyle style;
  final String title;
  final String value;
  final VoidCallback onTap;

  /// 手機才有：圖示都放在 24 的透明框裡置中，標題才會對齊。
  final FmpIcons? icon;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final radius = style.groupRadius - SettingsGroup.inset;
    return ShellButton(
      onTap: onTap,
      focusRadius: radius,
      builder: (context, hovered) => AnimatedContainer(
        duration: FmpMotion.fast,
        constraints: BoxConstraints(minHeight: style.rowHeight),
        decoration: BoxDecoration(
          color: colors.fill.withValues(
            alpha: hovered && !style.touch ? colors.fill.a : 0,
          ),
          borderRadius: BorderRadius.circular(radius),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              if (icon case final icon?) ...[
                SizedBox.square(
                  dimension: 24,
                  child: Center(
                    child: FmpIcon(icon, size: 20, color: colors.label),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: style.title.copyWith(color: colors.label),
                    ),
                    if (detail case final detail?)
                      Text(
                        detail,
                        style: style.detail.copyWith(color: colors.label2),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ConstrainedBox(
                // 值最寬到一列的 .58，超過就截斷，不擠掉標題。
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * .58,
                ),
                // 值換了是內容替換：舊的淡出、新的淡入，減少動態效果時照樣
                // （`docs/design/DESIGN.md`〈狀態變化對照〉）。
                child: PreservedSwitcher(
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    key: ValueKey(value),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.title.copyWith(color: colors.label2).tabular,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              FmpIcon(FmpIcons.updown, size: 14, color: colors.label3),
            ],
          ),
        ),
      ),
    );
  }
}

/// 單選的一格：上面一張示意圖，下面名字、選用的說明。選中時圖往內讓出一圈
/// 外框、名字變粗、右邊打勾；外框的外緣就是格子的邊，選哪個都對齊。
class SettingsChoice extends StatelessWidget {
  const SettingsChoice({
    super.key,
    required this.style,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.aspectRatio,
    required this.preview,
    this.detail,
  });

  final SettingsStyle style;
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;
  final double aspectRatio;
  final CustomPainter preview;

  static const _radius = 12.0;

  /// 外框 2 加上留白 2。
  static const _ring = 4.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    return ShellButton(
      onTap: onTap,
      selected: selected,
      focusRadius: _radius,
      builder: (context, hovered) {
        final edge = hovered ? colors.label3 : colors.sepStrong;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: aspectRatio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: selected ? _ring : 0),
                    duration: FmpMotion.mid,
                    curve: FmpMotion.outCurve,
                    builder: (context, inset, child) {
                      final radius = BorderRadius.circular(_radius - inset);
                      return Padding(
                        padding: EdgeInsets.all(inset),
                        child: DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: BoxDecoration(
                            borderRadius: radius,
                            border: Border.all(
                              // 選中時只留外面那一圈。
                              color: edge.withValues(
                                alpha: edge.a * (1 - inset / _ring).clamp(0, 1),
                              ),
                            ),
                          ),
                          child: ClipRRect(borderRadius: radius, child: child),
                        ),
                      );
                    },
                    child: CustomPaint(painter: preview),
                  ),
                  PreservedFade(
                    opacity: selected ? 1 : 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(_radius),
                        border: Border.all(color: colors.label, width: 2),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.title.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                      color: colors.label,
                    ),
                  ),
                ),
                PreservedFade(
                  opacity: selected ? 1 : 0,
                  child: FmpIcon(
                    FmpIcons.check,
                    size: 16,
                    strokeWidth: 2.4,
                    color: colors.label,
                  ),
                ),
              ],
            ),
            if (detail case final detail?)
              Text(detail, style: style.detail.copyWith(color: colors.label2)),
            const SizedBox(height: 4),
          ],
        );
      },
    );
  }
}

/// 三個 [SettingsChoice] 平分寬度，每個寬度都放得下。
class SettingsChoices extends StatelessWidget {
  const SettingsChoices({
    super.key,
    required this.label,
    required this.style,
    required this.children,
  });

  /// 給螢幕閱讀器：這一排在選什麼。
  final String label;
  final SettingsStyle style;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    container: true,
    explicitChildNodes: true,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0) SizedBox(width: style.tileGap),
          Expanded(child: child),
        ],
      ],
    ),
  );
}
