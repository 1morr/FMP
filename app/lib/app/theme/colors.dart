import 'package:material_ui/material_ui.dart';

const _ink = Color(0xFF141616);
const _white = Color(0xFFFFFFFF);
const _paper = Color(0xFFF4F5F5);

/// 中性色與功能色的 token（`docs/design/DESIGN.md`〈顏色〉），深淺色
/// 各一份。畫面讀 `context.fmpColors`，不寫死色值。
///
/// 玻璃的邊光與高光（`--glass-rim-a/b`、`--glass-sheen`）屬於玻璃元件，不在這裡。
@immutable
class FmpColors extends ThemeExtension<FmpColors> {
  const FmpColors({
    required this.bg,
    required this.group,
    required this.cell,
    required this.cell2,
    required this.cellHover,
    required this.card,
    required this.cardHover,
    required this.label,
    required this.label2,
    required this.label3,
    required this.label4,
    required this.sep,
    required this.sepStrong,
    required this.fill,
    required this.fill2,
    required this.danger,
    required this.warn,
    required this.member,
    required this.memberInk,
    required this.paid,
    required this.ok,
    required this.scrim,
    required this.coverRing,
    required this.glassSolid,
    required this.glassInk,
    required this.glassInk2,
    required this.glassPress,
    required this.accent,
    required this.accentFill,
    required this.accentInk,
    required this.accentSoft,
  });

  factory FmpColors.of(Brightness brightness) => switch (brightness) {
    Brightness.dark => const FmpColors(
      bg: Color(0xFF0D0D0D),
      group: Color(0xFF191A1A),
      cell: Color(0xFF191A1A),
      cell2: Color(0xFF212224),
      cellHover: Color(0xFF1F2021),
      card: Color(0xFF151617),
      cardHover: Color(0xFF1C1D1E),
      label: _paper,
      label2: Color.fromRGBO(236, 239, 239, .66),
      label3: Color.fromRGBO(236, 239, 239, .50),
      label4: Color.fromRGBO(236, 239, 239, .22),
      sep: Color.fromRGBO(255, 255, 255, .09),
      sepStrong: Color.fromRGBO(255, 255, 255, .16),
      fill: Color.fromRGBO(255, 255, 255, .085),
      fill2: Color.fromRGBO(255, 255, 255, .15),
      danger: Color(0xFFFF7167),
      warn: Color(0xFFFFC23D),
      member: Color(0xFFF2B51D),
      memberInk: Color(0xFF2E2300),
      paid: Color(0xFFF2B51D),
      ok: Color(0xFF42D88A),
      scrim: Color.fromRGBO(0, 0, 0, .46),
      coverRing: Color.fromRGBO(255, 255, 255, .08),
      glassSolid: Color(0xFF232425),
      glassInk: _white,
      glassInk2: Color.fromRGBO(255, 255, 255, .93),
      glassPress: Color.fromRGBO(255, 255, 255, .15),
      accent: _white,
      accentFill: _paper,
      accentInk: _ink,
      accentSoft: Color.fromRGBO(255, 255, 255, .16),
    ),
    Brightness.light => const FmpColors(
      bg: _white,
      group: Color(0xFFF1F2F2),
      cell: _white,
      cell2: Color(0xFFF1F2F2),
      cellHover: Color(0xFFF4F5F5),
      card: Color(0xFFF6F7F7),
      cardHover: Color(0xFFF0F1F1),
      label: _ink,
      label2: Color.fromRGBO(20, 23, 23, .66),
      label3: Color.fromRGBO(20, 23, 23, .60),
      label4: Color.fromRGBO(20, 23, 23, .18),
      sep: Color.fromRGBO(20, 23, 23, .10),
      sepStrong: Color.fromRGBO(20, 23, 23, .18),
      fill: Color.fromRGBO(20, 23, 23, .06),
      fill2: Color.fromRGBO(20, 23, 23, .11),
      danger: Color(0xFFC22A1E),
      warn: Color(0xFFB87800),
      member: Color(0xFFF2B51D),
      memberInk: Color(0xFF2E2300),
      paid: Color(0xFF644600),
      ok: Color(0xFF148A4C),
      scrim: Color.fromRGBO(18, 22, 22, .26),
      coverRing: Color.fromRGBO(0, 0, 0, .07),
      glassSolid: Color(0xFFF6F7F7),
      glassInk: Color(0xFF131515),
      glassInk2: Color.fromRGBO(19, 21, 21, .80),
      glassPress: Color.fromRGBO(19, 21, 21, .09),
      accent: _ink,
      accentFill: _ink,
      accentInk: _white,
      accentSoft: Color.fromRGBO(20, 23, 23, .08),
    ),
  };

  /// 頁面底色；[group] 是頁面上一組列的實心底（設定）。
  final Color bg;
  final Color group;

  /// 實心內容的底；[cell2] 是封面佔位、縮圖底。
  final Color cell;
  final Color cell2;
  final Color cellHover;

  /// 首頁榜卡的底，比背景只亮一點；滑鼠移上去時 [cardHover]。
  final Color card;
  final Color cardHover;

  /// 文字：主要，以及次要、第三、第四層。
  final Color label;
  final Color label2;
  final Color label3;
  final Color label4;

  final Color sep;
  final Color sepStrong;
  final Color fill;
  final Color fill2;

  final Color danger;
  final Color warn;

  /// 存取等級的徽章：需會員的底與字，需付費的外框與字。
  final Color member;
  final Color memberInk;
  final Color paid;
  final Color ok;
  final Color scrim;

  /// 封面外緣 0.5 的細線（`--cover-ring`）。
  final Color coverRing;

  /// 玻璃效果「關閉」與厚玻璃的實心底。
  final Color glassSolid;

  /// 玻璃上的文字、次要文字、按下與選取的底。
  final Color glassInk;
  final Color glassInk2;
  final Color glassPress;

  /// 主要動作、選取與正在播放：文字與圖示、實心底、底上的字、淡底。一律是文字
  /// 的黑白，沒有強調色（決定 0129）。
  final Color accent;
  final Color accentFill;
  final Color accentInk;
  final Color accentSoft;

  /// 播放頁的封面色場上用的 token：深色主題白字、淺色主題深字，次要字與填色
  /// 比頁面上濃，壓在有顏色的底上才讀得到。大面積的顏色只有封面的。
  static FmpColors onField(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final base = FmpColors.of(brightness);
    final label = dark ? _white : _ink;
    Color on(double onDark, double onLight) =>
        (dark ? _white : const Color(0xFF0E1212)).withValues(
          alpha: dark ? onDark : onLight,
        );
    return FmpColors(
      bg: base.bg,
      group: base.group,
      cell: base.cell,
      cell2: base.cell2,
      cellHover: on(.08, .05),
      card: base.card,
      cardHover: base.cardHover,
      label: label,
      label2: on(.80, .76),
      label3: on(.62, .67),
      label4: on(.30, .30),
      sep: on(.15, .10),
      sepStrong: base.sepStrong,
      fill: on(.13, .08),
      fill2: on(.24, .20),
      danger: base.danger,
      warn: base.warn,
      member: base.member,
      memberInk: base.memberInk,
      paid: base.paid,
      ok: base.ok,
      scrim: base.scrim,
      coverRing: base.coverRing,
      glassSolid: base.glassSolid,
      glassInk: base.glassInk,
      glassInk2: base.glassInk2,
      glassPress: base.glassPress,
      accent: label,
      accentFill: label,
      accentInk: dark ? _ink : _white,
      accentSoft: base.accentSoft,
    );
  }

  /// token 只由 [FmpColors.of] 產生，不逐欄覆寫。
  @override
  FmpColors copyWith() => this;

  /// 深淺色切換時 `MaterialApp` 用它做過場。
  @override
  FmpColors lerp(FmpColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return FmpColors(
      bg: l(bg, other.bg),
      group: l(group, other.group),
      cell: l(cell, other.cell),
      cell2: l(cell2, other.cell2),
      cellHover: l(cellHover, other.cellHover),
      card: l(card, other.card),
      cardHover: l(cardHover, other.cardHover),
      label: l(label, other.label),
      label2: l(label2, other.label2),
      label3: l(label3, other.label3),
      label4: l(label4, other.label4),
      sep: l(sep, other.sep),
      sepStrong: l(sepStrong, other.sepStrong),
      fill: l(fill, other.fill),
      fill2: l(fill2, other.fill2),
      danger: l(danger, other.danger),
      warn: l(warn, other.warn),
      member: l(member, other.member),
      memberInk: l(memberInk, other.memberInk),
      paid: l(paid, other.paid),
      ok: l(ok, other.ok),
      scrim: l(scrim, other.scrim),
      coverRing: l(coverRing, other.coverRing),
      glassSolid: l(glassSolid, other.glassSolid),
      glassInk: l(glassInk, other.glassInk),
      glassInk2: l(glassInk2, other.glassInk2),
      glassPress: l(glassPress, other.glassPress),
      accent: l(accent, other.accent),
      accentFill: l(accentFill, other.accentFill),
      accentInk: l(accentInk, other.accentInk),
      accentSoft: l(accentSoft, other.accentSoft),
    );
  }
}
