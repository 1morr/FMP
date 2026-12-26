import 'package:fmp/app/theme/accent.dart';
import 'package:material_ui/material_ui.dart';

const _ink = Color(0xFF141616);
const _white = Color(0xFFFFFFFF);
const _paper = Color(0xFFF4F5F5);

/// 中性色、功能色與強調色的 token（`docs/design/DESIGN.md`〈顏色〉），深淺色
/// 各一份。畫面讀 `context.fmpColors`，不寫死色值。
///
/// 玻璃的邊光與高光（`--glass-rim-a/b`、`--glass-sheen`）屬於玻璃元件，不在這裡。
@immutable
class FmpColors extends ThemeExtension<FmpColors> {
  const FmpColors({
    required this.bg,
    required this.bgGrouped,
    required this.cell,
    required this.cell2,
    required this.cellHover,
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
    this.accentChoice = Accent.none,
  });

  factory FmpColors.of(Brightness brightness, Accent accent) =>
      switch (brightness) {
        Brightness.dark => FmpColors(
          bg: const Color(0xFF0D0D0D),
          bgGrouped: const Color(0xFF0D0D0D),
          cell: const Color(0xFF191A1A),
          cell2: const Color(0xFF212224),
          cellHover: const Color(0xFF1F2021),
          label: _paper,
          label2: const Color.fromRGBO(236, 239, 239, .66),
          label3: const Color.fromRGBO(236, 239, 239, .50),
          label4: const Color.fromRGBO(236, 239, 239, .22),
          sep: const Color.fromRGBO(255, 255, 255, .09),
          sepStrong: const Color.fromRGBO(255, 255, 255, .16),
          fill: const Color.fromRGBO(255, 255, 255, .085),
          fill2: const Color.fromRGBO(255, 255, 255, .15),
          danger: const Color(0xFFFF7167),
          warn: const Color(0xFFFFC23D),
          ok: const Color(0xFF42D88A),
          scrim: const Color.fromRGBO(0, 0, 0, .46),
          coverRing: const Color.fromRGBO(255, 255, 255, .08),
          glassSolid: const Color(0xFF232425),
          glassInk: _white,
          glassInk2: const Color.fromRGBO(255, 255, 255, .93),
          glassPress: const Color.fromRGBO(255, 255, 255, .15),
          accent: accent.tone300,
          // 無強調色時深色的按鈕底改淺色、字改墨色。
          accentFill: accent == Accent.none ? _paper : accent.tone500,
          accentInk: accent == Accent.none ? _ink : _white,
          accentSoft: accent.softDark,
          accentChoice: accent,
        ),
        Brightness.light => FmpColors(
          bg: _white,
          bgGrouped: const Color(0xFFF1F2F2),
          cell: _white,
          cell2: const Color(0xFFF1F2F2),
          cellHover: const Color(0xFFF4F5F5),
          label: _ink,
          label2: const Color.fromRGBO(20, 23, 23, .66),
          label3: const Color.fromRGBO(20, 23, 23, .60),
          label4: const Color.fromRGBO(20, 23, 23, .18),
          sep: const Color.fromRGBO(20, 23, 23, .10),
          sepStrong: const Color.fromRGBO(20, 23, 23, .18),
          fill: const Color.fromRGBO(20, 23, 23, .06),
          fill2: const Color.fromRGBO(20, 23, 23, .11),
          danger: const Color(0xFFC22A1E),
          warn: const Color(0xFFB87800),
          ok: const Color(0xFF148A4C),
          scrim: const Color.fromRGBO(18, 22, 22, .26),
          coverRing: const Color.fromRGBO(0, 0, 0, .07),
          glassSolid: const Color(0xFFF6F7F7),
          glassInk: const Color(0xFF131515),
          glassInk2: const Color.fromRGBO(19, 21, 21, .80),
          glassPress: const Color.fromRGBO(19, 21, 21, .09),
          accent: accent.tone500,
          accentFill: accent.tone500,
          accentInk: _white,
          accentSoft: accent.softLight,
          accentChoice: accent,
        ),
      };

  /// 頁面底色；群組列表（設定這類）的襯底是 [bgGrouped]。
  final Color bg;
  final Color bgGrouped;

  /// 實心內容的底；[cell2] 是封面佔位、縮圖底。
  final Color cell;
  final Color cell2;
  final Color cellHover;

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

  /// 強調色的文字與圖示、按鈕與開啟中的底、底上的字、tinted 底。
  final Color accent;
  final Color accentFill;
  final Color accentInk;
  final Color accentSoft;

  /// 使用者選的強調色（設定的「外觀」）。
  final Accent accentChoice;

  /// 播放頁的封面色場上用的 token：深色主題白字、淺色主題深字，次要字與填色
  /// 比頁面上濃，壓在有顏色的底上才讀得到。沒有強調色，大面積的顏色只有封面的。
  static FmpColors onField(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final base = FmpColors.of(brightness, Accent.none);
    final label = dark ? _white : _ink;
    Color on(double onDark, double onLight) =>
        (dark ? _white : const Color(0xFF0E1212)).withValues(
          alpha: dark ? onDark : onLight,
        );
    return FmpColors(
      bg: base.bg,
      bgGrouped: base.bgGrouped,
      cell: base.cell,
      cell2: base.cell2,
      cellHover: on(.08, .05),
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
      bgGrouped: l(bgGrouped, other.bgGrouped),
      cell: l(cell, other.cell),
      cell2: l(cell2, other.cell2),
      cellHover: l(cellHover, other.cellHover),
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
      accentChoice: t < .5 ? accentChoice : other.accentChoice,
    );
  }
}
