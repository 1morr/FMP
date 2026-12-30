import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/platform/window_drag.dart';
import 'package:fmp/ui/queue/now_block.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/common/hairline.dart';
import 'package:material_ui/material_ui.dart';

/// 右側的實心面板：佇列（決定 0138、0142）。上面是正在播的那首，下面是接下來
/// 的歌。寬級貼在視窗右邊，左緣可以拖（[QueuePanelHandle]）；中寬度浮在內容上
/// （[floating]），帶圓角與陰影。
class QueuePanel extends StatelessWidget {
  const QueuePanel({
    super.key,
    required this.touch,
    this.floating = false,
    this.topInset = 0,
  });

  static const min = QueuePanelWidth.min;
  static const max = QueuePanelWidth.max;

  /// 常駐面板在 [window] 寬的視窗裡實際多寬：拖過就照 [chosen]，沒拖過時大
  /// 視窗寬一點；側欄 [side] 以外的內容至少留 [_contentMin]。
  static double widthIn(
    double window, {
    required double side,
    required double? chosen,
  }) => (chosen ?? (window >= 1700 ? 400.0 : 320.0)).clamp(
    min,
    (window - side - _contentMin).clamp(min, max),
  );
  static const _contentMin = 480.0;

  /// 浮動面板的寬。
  static double floatingWidth({required bool touch}) => touch ? 360 : 320;

  final bool touch;
  final bool floating;

  /// 貼齊視窗頂端時上面讓出的高度：狀態列，或 Windows 的視窗鈕那一列。這一塊
  /// 能拖動視窗。
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WindowDragArea(child: SizedBox(height: topInset + FmpSpace.s4)),
        const Expanded(child: _Content()),
      ],
    );
    if (!floating) {
      return ColoredBox(
        color: colors.bg,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: Hairline(axis: Axis.vertical, color: colors.sep),
            ),
            Positioned.fill(child: body),
          ],
        ),
      );
    }
    final radius = BorderRadius.circular(touch ? 22 : 14);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bg,
        borderRadius: radius,
        border: Border.all(color: colors.sepStrong, width: .5),
        boxShadow: Theme.of(context).brightness == Brightness.dark
            ? const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, .45),
                  offset: Offset(0, 10),
                  blurRadius: 30,
                ),
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, .35),
                  offset: Offset(0, 2),
                  blurRadius: 6,
                ),
              ]
            : const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, .14),
                  offset: Offset(0, 10),
                  blurRadius: 30,
                ),
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, .08),
                  offset: Offset(0, 2),
                  blurRadius: 6,
                ),
              ],
      ),
      child: ClipRRect(borderRadius: radius, child: body),
    );
  }
}

class _Content extends StatelessWidget {
  const _Content();

  /// 大封面底下留給曲名、「接下來」與大約兩列；其他的往下捲。預設寬度時，視窗
  /// 縮到最矮（560）也放得下整張大封面，所以加歌、改高度都不會換版面。
  static const _belowCover = 256.0;

  /// 面板更寬時不用大封面：再大就不清楚，也佔掉清單。
  static const _largestCover = 400.0;

  /// 面板寬、視窗又矮時，大封面最多縮到這麼小。
  static const _smallestLarge = 160.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final full = box.maxWidth - 2 * FmpSpace.s4;
      final room = box.maxHeight - _belowCover;
      final large = full <= _largestCover && room >= _smallestLarge;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 小封面旁邊就是曲名，貼著頂會太近；大封面四邊一樣寬，不用再讓。
          if (!large) const SizedBox(height: FmpSpace.s6),
          Padding(
            padding: const EdgeInsets.only(
              left: FmpSpace.s4,
              right: FmpSpace.s2,
            ),
            child: NowBlock(
              cover: large
                  ? math.min(full, room)
                  : (box.maxHeight < 700 ? 72 : 96),
              beside: !large,
            ),
          ),
          const SizedBox(height: FmpSpace.s6),
          const Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: FmpSpace.s2),
              child: UpNext(),
            ),
          ),
        ],
      );
    },
  );
}

/// 面板的左緣：拖動改寬度（[onDrag] 給新的寬度，放開時 [onDragEnd]），雙擊
/// 回到預設（[onReset]）。
class QueuePanelHandle extends StatefulWidget {
  const QueuePanelHandle({
    super.key,
    required this.width,
    required this.onDrag,
    required this.onDragEnd,
    required this.onReset,
  });

  /// 抓得到的寬。
  static const grip = 12.0;

  /// 面板現在的寬度。
  final double width;
  final ValueChanged<double> onDrag;
  final VoidCallback onDragEnd;
  final VoidCallback onReset;

  @override
  State<QueuePanelHandle> createState() => _QueuePanelHandleState();
}

class _QueuePanelHandleState extends State<QueuePanelHandle> {
  bool _hovered = false;

  /// 開始拖時滑鼠在哪裡、面板多寬；沒在拖是 null。
  ({double x, double width})? _from;

  void _end() {
    setState(() => _from = null);
    widget.onDragEnd();
  }

  @override
  Widget build(BuildContext context) {
    final color = context.fmpColors.label2;
    return Semantics(
      label: context.t.shell.panel.resize,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 左緣一直在滑鼠底下，不差起手那幾個點。
          dragStartBehavior: DragStartBehavior.down,
          onDoubleTap: widget.onReset,
          onHorizontalDragStart: (details) => setState(
            () => _from = (x: details.globalPosition.dx, width: widget.width),
          ),
          onHorizontalDragUpdate: (details) {
            final from = _from!;
            widget.onDrag(from.width + from.x - details.globalPosition.dx);
          },
          onHorizontalDragEnd: (_) => _end(),
          onHorizontalDragCancel: () {
            if (_from != null) _end();
          },
          child: Center(
            child: AnimatedContainer(
              duration: FmpMotion.fast,
              width: 3,
              decoration: BoxDecoration(
                color: color.withValues(
                  alpha: _from != null
                      ? .8
                      : _hovered
                      ? .45
                      : 0,
                ),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
