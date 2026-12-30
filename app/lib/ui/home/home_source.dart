import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/home_source.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁現在看哪個音源：選過的那個（[homeSourceProvider]），它沒有榜了就是全部（null）。
String? shownSourceOf(ChartsState charts, String? chosen) =>
    charts.charts.any((c) => c.manifest.id == chosen) ? chosen : null;

/// 切換音源：一排 chip；超過 [_most] 個音源，或滑鼠版面放不下時收成一顆，點開再選。
/// 手機放不下時橫著捲。
class HomeSourceFilter extends ConsumerWidget {
  const HomeSourceFilter({
    super.key,
    required this.sources,
    required this.selected,
    required this.width,
  });

  /// 首頁有東西的音源。
  final List<PluginManifest> sources;
  final String? selected;

  /// 這一排最多多寬。
  final double width;

  static const _most = 4;

  static String _nameOf(PluginManifest source) =>
      source.mark?.short ?? source.name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final table = FormFactor.of(context).density == Density.pointer;
    final all = context.t.search.all;
    void select(String? id) => ref.read(homeSourceProvider.notifier).set(id);
    if (sources.length > _most || table && !_fits(context, all)) {
      return _menuButton(context, select, table: table);
    }
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: context.t.home.sources,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: FmpSpace.s2,
        children: [
          FilterChipButton.roomy(
            label: all,
            on: selected == null,
            table: table,
            onTap: () => select(null),
          ),
          for (final source in sources)
            FilterChipButton.roomy(
              label: _nameOf(source),
              pluginId: source.id,
              on: selected == source.id,
              table: table,
              onTap: () => select(source.id),
            ),
        ],
      ),
    );
  }

  bool _fits(BuildContext context, String all) {
    double chip(String label, {required bool icon}) =>
        FilterChipButton.roomyWidth(context, label, table: true, icon: icon);
    final needed =
        chip(all, icon: false) +
        [
          for (final source in sources)
            FmpSpace.s2 + chip(_nameOf(source), icon: source.mark != null),
        ].fold(0.0, (sum, w) => sum + w);
    return needed <= width - InterfaceScale.slackOf(context);
  }

  Widget _menuButton(
    BuildContext context,
    void Function(String?) select, {
    required bool table,
  }) {
    final chosen = sources.where((s) => s.id == selected).firstOrNull;
    return Builder(
      builder: (context) => FilterChipButton.roomy(
        label: chosen == null ? context.t.home.allSources : _nameOf(chosen),
        pluginId: chosen?.id,
        on: false,
        table: table,
        trailingIcon: FmpIcons.chevD,
        onTap: () async {
          final box = context.findRenderObject()! as RenderBox;
          final picked = await showGlassMenu<({String? id})>(
            context: context,
            at: box.localToGlobal(
              box.size.bottomLeft(const Offset(0, FmpSpace.s1)),
            ),
            origin: box.localToGlobal(box.size.center(Offset.zero)),
            entries: [
              GlassMenuItem(
                value: (id: null),
                label: context.t.home.allSources,
                checked: chosen == null,
              ),
              for (final source in sources)
                GlassMenuItem(
                  value: (id: source.id),
                  label: _nameOf(source),
                  checked: source.id == chosen?.id,
                ),
            ],
          );
          if (picked != null) select(picked.id);
        },
      ),
    );
  }
}
