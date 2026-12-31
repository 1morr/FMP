import 'package:flutter/gestures.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

/// 拖動調整順序的把手，佇列與歌單共用。
class DragHandle extends StatelessWidget {
  const DragHandle({super.key, required this.label, required this.size});

  final String label;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: SizedBox.square(
        dimension: size,
        child: Center(
          child: FmpIcon(
            FmpIcons.drag,
            size: size > 30 ? 20 : 16,
            color: context.fmpColors.label2,
          ),
        ),
      ),
    ),
  );
}

/// 拖起來的那列：浮起的實心底。
class LiftedRow extends StatelessWidget {
  const LiftedRow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: context.fmpColors.cell2,
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, .25),
            blurRadius: 30,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: child,
    ),
  );
}

/// 包在拖起來的那列外面，它在畫面上的期間就是拖動的期間。框架取消拖動（系統打斷、
/// 項目數變了）時不叫 `onReorderEnd`，只有這樣才知道每一種結束。
class DragWatch extends StatefulWidget {
  const DragWatch({super.key, required this.onChanged, required this.child});

  /// 開始是 true、結束是 false；都在建構途中叫，不能當場 `setState`。
  final ValueChanged<bool> onChanged;
  final Widget child;

  @override
  State<DragWatch> createState() => _DragWatchState();
}

class _DragWatchState extends State<DragWatch> {
  @override
  void initState() {
    super.initState();
    widget.onChanged(true);
  }

  @override
  void dispose() {
    widget.onChanged(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 觸控按住 380 毫秒拿起來（決定 0172 的樣稿；框架預設 500）。
class HoldToDragListener extends ReorderableDragStartListener {
  const HoldToDragListener({
    super.key,
    required super.index,
    required super.child,
  });

  static const delay = Duration(milliseconds: 380);

  @override
  MultiDragGestureRecognizer createRecognizer() =>
      DelayedMultiDragGestureRecognizer(debugOwner: this, delay: delay);
}
