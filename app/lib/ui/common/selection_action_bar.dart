import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/glass_menu.dart' show globalRectOf;
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/now_playing/transport_bar.dart';
import 'package:fmp/ui/now_playing/volume_button.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:fmp/ui/common/hairline.dart';
import 'package:material_ui/material_ui.dart';

/// 多選動作列現在在畫面上：提示要讓到它上面（外殼）。
final selectionBarShownProvider = NotifierProvider<SelectionBarShown, bool>(
  SelectionBarShown.new,
);

class SelectionBarShown extends Notifier<bool> {
  final _slots = <Object>{};

  @override
  bool build() => false;

  void mark(Object slot, {required bool shown}) {
    shown ? _slots.add(slot) : _slots.remove(slot);
    if (ref.mounted) state = _slots.isNotEmpty;
  }
}

/// 多選動作列（[bar]，null 是沒有）在頁面上的位置，首頁與搜尋共用：在播放列上方
/// 置中，出現與消失從底部滑上來。
///
/// 播放列右端上方是音量浮層的地方，動作列一律讓開，不管浮層現在開著沒有，兩個先後
/// 出現才不會跳：置中會碰到就往左移，左邊也不夠（視窗很窄、字又長）就高一層。
class SelectionBarSlot extends ConsumerStatefulWidget {
  const SelectionBarSlot({super.key, required this.bar});

  final Widget? bar;

  @override
  ConsumerState<SelectionBarSlot> createState() => _SelectionBarSlotState();
}

class _SelectionBarSlotState extends ConsumerState<SelectionBarSlot> {
  late final _shown = ref.read(selectionBarShownProvider.notifier);

  /// 蓋在別的頁底下的不算；畫完這一幀才改，build 途中不能改 provider。
  void _tell() {
    final shown =
        widget.bar != null && (ModalRoute.isCurrentOf(context) ?? true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _shown.mark(this, shown: shown);
    });
  }

  @override
  void dispose() {
    final shown = _shown;
    scheduleMicrotask(() => shown.mark(this, shown: false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bar = widget.bar;
    _tell();
    final playing = ref.watch(playbackProvider.select((s) => s != null));
    final touch = FormFactor.of(context).density == Density.touch;
    return CustomSingleChildLayout(
      delegate: _BarPlace(
        page: ShellInsets.of(context),
        transport: playing ? ShellInsets.transportOf(context) : null,
        height: TransportBar.heightOf(touch: touch),
        volume: !touch,
      ),
      child: AppearSwitcher(
        // 視窗很窄、系統的字又放得很大時才會縮。
        child: bar == null
            ? null
            : FittedBox(
                key: const ValueKey('selection bar fit'),
                fit: BoxFit.scaleDown,
                child: bar,
              ),
      ),
    );
  }
}

class _BarPlace extends SingleChildLayoutDelegate {
  const _BarPlace({
    required this.page,
    required this.transport,
    required this.height,
    required this.volume,
  });

  final EdgeInsets page;

  /// 播放列的左、右、底；沒有在播是 null。
  final EdgeInsets? transport;
  final double height;

  /// 有喇叭鈕（觸控沒有）。
  final bool volume;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, constraints.maxWidth - page.horizontal),
        maxHeight: constraints.maxHeight,
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    final centered = (page.left + size.width - page.right - child.width) / 2;
    final transport = this.transport;
    if (transport == null) {
      return Offset(centered, size.height - FmpSpace.s6 - child.height);
    }
    final room = size.width - transport.horizontal;
    final spare = math.max(0.0, room - TransportBar.maxWidth) / 2;
    final top = size.height - transport.bottom - height;
    final low = top - FmpSpace.s4 - child.height;
    // 音量浮層的左緣，再空一段。
    final limit =
        size.width -
        transport.right -
        spare -
        VolumeButton.panel.width -
        VolumeButton.gap;
    if (!volume || centered + child.width <= limit) {
      return Offset(centered, low);
    }
    final shifted = limit - child.width;
    if (shifted >= transport.left + spare) return Offset(shifted, low);
    return Offset(
      centered,
      top - 2 * VolumeButton.gap - VolumeButton.panel.height - child.height,
    );
  }

  @override
  bool shouldRelayout(_BarPlace old) =>
      old.page != page ||
      old.transport != transport ||
      old.height != height ||
      old.volume != volume;
}

/// 桌面與平板的浮動動作列（`.srh-dact`）：「已選擇 n 首｜下一首播放｜加入
/// 佇列｜×」，玻璃膠囊、在內容欄置中。
class SelectionActionBar extends StatelessWidget {
  const SelectionActionBar({
    super.key,
    required this.count,
    required this.onAction,
    required this.onClear,
    this.removable = false,
  });

  final int count;

  static const height = 44.0;

  /// 按了哪一個，與那顆按鈕的位置（全域座標）。
  final void Function(TrackAction action, Rect from) onAction;

  /// 自己的歌單：多一顆「移除」。
  final bool removable;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    Widget action(FmpIcons icon, String label, TrackAction value) => Builder(
      builder: (context) => ShellButton(
        onTap: () => onAction(value, globalRectOf(context)),
        label: label,
        focusRadius: 999,
        // 觸控的點擊區上下補到 44，剛好是整條玻璃的高。
        hitPadding: touch ? const EdgeInsets.symmetric(vertical: 6) : null,
        builder: (context, hovered) => Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: hovered ? colors.glassPress : null,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FmpIcon(icon, size: 16, color: colors.glassInk),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                  color: colors.glassInk,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Glass(
      radius: 22,
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.only(left: 16, right: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                t.search.selection.selected(count: count),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                  color: colors.glassInk,
                ),
              ),
              const SizedBox(width: 10),
              action(
                FmpIcons.nextUp,
                t.queue.actions.playNext,
                TrackAction.playNext,
              ),
              const SizedBox(width: 2),
              action(
                FmpIcons.queue,
                t.queue.actions.addToQueue,
                TrackAction.addToQueue,
              ),
              const SizedBox(width: 2),
              action(
                FmpIcons.plus,
                t.playlist.addTo.title,
                TrackAction.addToPlaylist,
              ),
              if (removable) ...[
                const SizedBox(width: 2),
                action(
                  FmpIcons.trash,
                  t.playlist.removeShort,
                  TrackAction.removeFromPlaylist,
                ),
              ],
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: SizedBox(
                  height: 20,
                  child: Hairline(
                    axis: Axis.vertical,
                    thickness: 1,
                    color: colors.glassInk.withValues(alpha: .14),
                  ),
                ),
              ),
              PlainIconButton(
                icon: FmpIcons.close,
                tooltip: t.search.selection.clear,
                // 觸控的點擊區 44（`DESIGN.md`〈無障礙〉），滑鼠照稿 32。
                size: touch ? 44 : 32,
                focusable: true,
                onTap: onClear,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
