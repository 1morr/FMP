import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/platform/traffic_lights.dart';
import 'package:fmp/platform/window_drag.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/playlist_nav.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 中寬度的玻璃細欄（`FMP.rail`，`docs/design/DESIGN.md`〈中寬度〉）：搜尋、首頁、
/// 音樂庫、自己的歌單的封面（[PlaylistNav.rail]），底部設定。只有圖示，名字在滑鼠
/// 提示與報讀裡（決定 0172）。外框寬 [width]。
class NavRail extends StatelessWidget {
  const NavRail({
    super.key,
    required this.current,
    required this.touch,
    required this.onSelect,
    required this.onCreate,
    this.playlist,
  });

  /// 外框寬度。
  static const double width = 80;

  final Destination current;

  /// 正開著的自己的歌單。
  final LocalPlaylistRef? playlist;
  final bool touch;
  final ValueChanged<Destination> onSelect;

  /// 按了「＋」。
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    Widget item(Destination d) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: _RailItem(
        destination: d,
        label: d.label(t),
        selected: d == current && playlist == null,
        touch: touch,
        onTap: () => onSelect(d),
      ),
    );
    return Glass(
      variant: GlassVariant.side,
      radius: touch ? 22 : 16,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: t.shell.nav.label,
        child: Padding(
          padding: touch
              ? const EdgeInsets.fromLTRB(6, 6, 6, 8)
              : const EdgeInsets.fromLTRB(6, 0, 6, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 紅綠燈的位置，也是拖動視窗的地方。
              if (!touch)
                const WindowDragArea(
                  child: TrafficLightsGap(shown: 52, hidden: 6),
                ),
              item(Destination.search),
              item(Destination.home),
              item(Destination.library),
              Expanded(
                child: PlaylistNav.rail(
                  current: playlist,
                  touch: touch,
                  onCreate: onCreate,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: item(Destination.settings),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.destination,
    required this.label,
    required this.selected,
    required this.touch,
    required this.onTap,
  });

  final Destination destination;
  final String label;
  final bool selected;
  final bool touch;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final size = touch ? 44.0 : 40.0;
    return Center(
      child: ShellButton(
        onTap: onTap,
        selected: selected,
        tooltip: label,
        label: label,
        focusRadius: 12,
        builder: (context, hovered) => AnimatedContainer(
          duration: FmpMotion.fast,
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? colors.glassPress
                : hovered
                ? colors.glassInk.withValues(alpha: .07)
                : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: FmpIcon(
            destination.icon,
            size: touch ? 24 : 20,
            strokeWidth: 1.7,
            color: selected ? colors.accent : colors.glassInk,
          ),
        ),
      ),
    );
  }
}
