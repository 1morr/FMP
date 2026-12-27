import 'package:flutter/foundation.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/settings/settings_controls.dart';
import 'package:fmp/ui/settings/settings_sections.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 設定：每個寬度都是一頁從頭捲到底，不分分類。內容夠寬時區塊標題放左欄、
/// 選項放右欄；放不下就疊成一欄；手機把「玻璃效果」收成一列加選單。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  /// 捲過這個位置，大標題就讓進頂列的小標題（同首頁）。
  static const _titleGoneOffset = 40.0;

  final _scroll = ScrollController();
  final _scrolled = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateScrolled);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _scrolled.dispose();
    super.dispose();
  }

  void _updateScrolled() => _scrolled.value = _scroll.offset > _titleGoneOffset;

  @override
  Widget build(BuildContext context) {
    final form = FormFactor.of(context);
    final phone = form.widthClass == WidthClass.narrow;
    final touch = form.density == Density.touch;
    final style = SettingsStyle.of(touch: touch || phone);
    final colors = context.fmpColors;
    final insets = ShellInsets.of(context);
    final bar = ShellInsets.topBarOf(context);
    final title = context.t.shell.nav.settings;

    final body = Padding(
      padding: EdgeInsets.fromLTRB(
        phone ? 20 : insets.left,
        insets.top,
        // 播放列左右各留 24；這裡一樣，兩個才在同一條中線上。
        phone ? 20 : FmpSpace.s6,
        insets.bottom + 8,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: SettingsSection.maxWidth),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final twoColumns =
                  constraints.maxWidth >= SettingsSection.twoColumnWidth;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(title, style: context.fmpText.large),
                  ),
                  if (twoColumns) const SizedBox(height: 8),
                  AppearanceSection(
                    style: style,
                    twoColumns: twoColumns,
                    phone: phone,
                  ),
                  if (!phone)
                    GlassSection(style: style, twoColumns: twoColumns),
                  PlaybackSection(
                    style: style,
                    twoColumns: twoColumns,
                    phone: phone,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    return Stack(
      children: [
        Positioned.fill(
          // 視窗拉高、內容變矮時捲動位置會被帶回來，這時捲動位置的 listener
          // 不會響，要另外聽；不然大標題和頂列的小標題會同時在。
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (notification) {
              if (notification.depth == 0) _updateScrolled();
              return false;
            },
            // Tab 走到的選項捲到沒被頂列與播放列蓋住的地方。
            child: NotificationListener<FocusMovedNotification>(
              onNotification: (moved) {
                revealInPage(moved.target);
                return true;
              },
              child: SingleChildScrollView(controller: _scroll, child: body),
            ),
          ),
        ),
        // 捲動後頂列底下淡出內容，小標題不壓在列上。
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: bar.top + bar.height + 24,
          child: IgnorePointer(
            child: _WhenScrolled(
              scrolled: _scrolled,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      colors.bg,
                      colors.bg,
                      colors.bg.withValues(alpha: 0),
                    ],
                    stops: const [0, .7, 1],
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: bar.top,
          left: bar.left,
          right: bar.right,
          height: bar.height,
          child: IgnorePointer(
            child: _WhenScrolled(
              key: const Key('settings-small-title'),
              scrolled: _scrolled,
              child: Align(
                alignment: phone ? Alignment.center : Alignment.centerLeft,
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: phone ? 17 : 15,
                    fontWeight: phone ? FontWeight.w600 : FontWeight.w700,
                    letterSpacing: 0,
                    color: colors.label,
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

/// 捲動後才淡入的東西；沒捲動時螢幕閱讀器也略過。
class _WhenScrolled extends StatelessWidget {
  const _WhenScrolled({super.key, required this.scrolled, required this.child});

  final ValueListenable<bool> scrolled;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: scrolled,
    builder: (context, scrolled, child) => ExcludeSemantics(
      excluding: !scrolled,
      child: PreservedFade(opacity: scrolled ? 1 : 0, child: child!),
    ),
    child: child,
  );
}
