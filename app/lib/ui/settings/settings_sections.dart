import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass_effect.dart';
import 'package:fmp/app/i18n/language.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/settings/settings_controls.dart';
import 'package:fmp/ui/settings/settings_previews.dart';
import 'package:material_ui/material_ui.dart';

// ---------------------------------------------------------------- 名字

String themeLabel(Translations t, ThemeMode mode) => switch (mode) {
  ThemeMode.system => t.settings.themeSystem,
  ThemeMode.light => t.settings.themeLight,
  ThemeMode.dark => t.settings.themeDark,
};

/// 每個語言用它自己的寫法（`settings.html`：繁體中文、简体中文、English），
/// 不跟介面語言翻譯。
String languageName(AppLocale locale) => switch (locale) {
  AppLocale.zhTw => '繁體中文',
  AppLocale.zhCn => '简体中文',
  AppLocale.en => 'English',
};

/// 設定「玻璃效果」的三個選項，由高到低（完整、輕量、關閉）。
const glassChoices = [GlassTier.refract, GlassTier.standard, GlassTier.minimal];

String glassLabel(Translations t, GlassTier tier) => switch (tier) {
  GlassTier.refract => t.settings.glassFull,
  GlassTier.standard => t.settings.glassLite,
  GlassTier.minimal => t.settings.glassOff,
};

/// 選項下方說明實際效果的一行（`docs/design/DESIGN.md`〈三級與平台〉）。
String glassHint(Translations t, GlassTier tier) => switch (tier) {
  GlassTier.refract => t.settings.glassFullHint,
  GlassTier.standard => t.settings.glassLiteHint,
  GlassTier.minimal => t.settings.glassOffHint,
};

String rewindLabel(Translations t, Duration rewind) => switch (rewind) {
  TemporaryPlayRewind.fromStart => t.settings.rewindStart,
  Duration.zero => t.settings.rewindNone,
  _ => t.settings.rewindSeconds(seconds: rewind.inSeconds),
};

// ---------------------------------------------------------------- 選單

/// 在 [anchor] 那一列下方、右緣對齊列尾的值打開單選選單；選了回傳那個值。
Future<T?> _choose<T>(
  BuildContext anchor,
  SettingsStyle style,
  List<GlassMenuItem<T>> items,
) {
  final box = anchor.findRenderObject()! as RenderBox;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  return showGlassMenu<T>(
    context: anchor,
    // 按的是列尾的值：從它底下長出來。
    origin: Offset(rect.right, rect.bottom + SettingsGroup.inset),
    at: Offset(
      rect.right - glassMenuWidth(touch: style.touch),
      rect.bottom + SettingsGroup.inset,
    ),
    entries: items,
  );
}

/// 一列設定，點了在這列下面打開 [items] 的選單，選了交給 [onChosen]。
class _MenuRow<T> extends StatelessWidget {
  const _MenuRow({
    required this.style,
    required this.title,
    required this.value,
    required this.items,
    required this.onChosen,
    this.icon,
    this.detail,
  });

  final SettingsStyle style;
  final String title;
  final String value;
  final List<GlassMenuItem<T>> Function() items;
  final ValueChanged<T> onChosen;
  final FmpIcons? icon;
  final String? detail;

  @override
  Widget build(BuildContext context) => SettingsRow(
    style: style,
    icon: icon,
    title: title,
    detail: detail,
    value: value,
    onTap: () async {
      final chosen = await _choose<T>(context, style, items());
      if (chosen != null) onChosen(chosen);
    },
  );
}

// ---------------------------------------------------------------- 區塊

/// 外觀：主題三張示意圖、語言。手機再加玻璃效果一列，選項的說明在選單裡。
class AppearanceSection extends ConsumerWidget {
  const AppearanceSection({
    super.key,
    required this.style,
    required this.twoColumns,
    required this.phone,
  });

  final SettingsStyle style;
  final bool twoColumns;
  final bool phone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final theme = ref.watch(themeModeProvider);
    final language = ref.watch(languageProvider);
    final glass = ref.watch(glassEffectProvider);
    return SettingsSection(
      title: t.settings.appearance,
      style: style,
      twoColumns: twoColumns,
      children: [
        SettingsChoices(
          label: t.settings.theme,
          style: style,
          children: [
            for (final mode in ThemeMode.values)
              SettingsChoice(
                style: style,
                label: themeLabel(t, mode),
                selected: mode == theme,
                aspectRatio: ThemePreview.aspectRatio(phone: phone),
                preview: ThemePreview(mode, phone: phone),
                onTap: () => ref.read(themeModeProvider.notifier).set(mode),
              ),
          ],
        ),
        SettingsGroup(
          style: style,
          children: [
            // 選單的值是存的寫法（[LanguageSetting.encodeChoice]）：跟隨系統也
            // 有一個值，選單回 null 才是沒選。
            _MenuRow<String>(
              style: style,
              icon: phone ? FmpIcons.language : null,
              title: t.settings.language,
              value: switch (language) {
                null => t.settings.languageSystemWith(
                  language: languageName(appLocaleFor(systemLocale())),
                ),
                final locale => languageName(locale),
              },
              items: () => [
                for (final locale in [null, ...AppLocale.values])
                  GlassMenuItem(
                    value: LanguageSetting.encodeChoice(locale),
                    label: locale == null
                        ? t.settings.languageSystem
                        : languageName(locale),
                    checked: locale == language,
                  ),
              ],
              onChosen: (choice) => ref
                  .read(languageProvider.notifier)
                  .set(LanguageSetting.decodeChoice(choice)),
            ),
            if (phone)
              _MenuRow<GlassTier>(
                style: style,
                icon: FmpIcons.layers,
                title: t.settings.glass,
                value: glassLabel(t, glass),
                items: () => [
                  for (final tier in glassChoices)
                    GlassMenuItem(
                      value: tier,
                      label: glassLabel(t, tier),
                      detail: glassHint(t, tier),
                      checked: tier == glass,
                    ),
                ],
                onChosen: ref.read(glassEffectProvider.notifier).set,
              ),
          ],
        ),
      ],
    );
  }
}

/// 桌面與中寬度的玻璃效果：三張示意圖，和主題同一個三欄格線。
class GlassSection extends ConsumerWidget {
  const GlassSection({
    super.key,
    required this.style,
    required this.twoColumns,
  });

  final SettingsStyle style;
  final bool twoColumns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final current = ref.watch(glassEffectProvider);
    return SettingsSection(
      title: t.settings.glass,
      style: style,
      twoColumns: twoColumns,
      children: [
        SettingsChoices(
          label: t.settings.glass,
          style: style,
          children: [
            for (final tier in glassChoices)
              SettingsChoice(
                style: style,
                label: glassLabel(t, tier),
                detail: glassHint(t, tier),
                selected: tier == current,
                aspectRatio: GlassPreview.aspectRatio,
                preview: GlassPreview(tier, context.fmpColors),
                onTap: () => ref.read(glassEffectProvider.notifier).set(tier),
              ),
          ],
        ),
      ],
    );
  }
}

/// 播放：臨時播放結束後從哪裡接著播。
class PlaybackSection extends ConsumerWidget {
  const PlaybackSection({
    super.key,
    required this.style,
    required this.twoColumns,
    required this.phone,
  });

  final SettingsStyle style;
  final bool twoColumns;
  final bool phone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final current = ref.watch(temporaryPlayRewindProvider);
    return SettingsSection(
      title: t.settings.playback,
      style: style,
      twoColumns: twoColumns,
      children: [
        SettingsGroup(
          style: style,
          children: [
            _MenuRow<Duration>(
              style: style,
              icon: phone ? FmpIcons.history : null,
              title: t.settings.rewind,
              detail: t.settings.rewindHint,
              value: rewindLabel(t, current),
              items: () => [
                for (final option in TemporaryPlayRewind.options)
                  GlassMenuItem(
                    value: option,
                    label: rewindLabel(t, option),
                    checked: option == current,
                  ),
              ],
              onChosen: ref.read(temporaryPlayRewindProvider.notifier).set,
            ),
          ],
        ),
      ],
    );
  }
}
