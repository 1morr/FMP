import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

/// 頁面頂列（手機 `.ptop`、桌面與中寬度 `.wtop`）的位置，相對於內容區：
/// 離頂 [top]、高 [height]，左右各內縮 [left]、[right]；右邊已讓出外殼自己
/// 放在頂列的東西（詳情面板鈕、Windows 視窗鈕）。
class ShellTopBar {
  const ShellTopBar({
    required this.top,
    required this.height,
    required this.left,
    required this.right,
  });

  final double top;
  final double height;
  final double left;
  final double right;

  @override
  bool operator ==(Object other) =>
      other is ShellTopBar &&
      other.top == top &&
      other.height == height &&
      other.left == left &&
      other.right == right;

  @override
  int get hashCode => Object.hash(top, height, left, right);
}

/// 外殼告訴頁面內容要留的邊距：上面到大標題，下面讓出 dock 或播放膠囊。
/// 內容照樣從玻璃底下捲過去，所以是捲動的 padding，不是裁切。也告訴頁面
/// 自己的頂列放在哪裡（[ShellTopBar]），以及常駐的詳情面板開著沒有。
class ShellInsets extends InheritedWidget {
  const ShellInsets({
    super.key,
    required this.padding,
    required this.topBar,
    this.detailPanelOpen = false,
    required super.child,
  });

  final EdgeInsets padding;
  final ShellTopBar topBar;

  /// 桌面寬版常駐的詳情面板開著（中寬度浮出來的不算）：首頁的繼續聽只在它
  /// 收起時出現（`docs/design/DESIGN.md`〈首頁〉）。
  final bool detailPanelOpen;

  static ShellInsets? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellInsets>();

  /// 不在外殼裡（例如單獨測一頁）時用頁面邊距。
  static EdgeInsets of(BuildContext context) =>
      _of(context)?.padding ?? EdgeInsets.all(context.fmpMetrics.pagePadding);

  /// 不在外殼裡時是頁面邊距內一條 50 高的列。
  static ShellTopBar topBarOf(BuildContext context) {
    if (_of(context)?.topBar case final bar?) return bar;
    final pad = context.fmpMetrics.pagePadding;
    return ShellTopBar(top: 0, height: 50, left: pad, right: pad);
  }

  /// 不在外殼裡時當成沒有詳情面板。
  static bool detailPanelOpenOf(BuildContext context) =>
      _of(context)?.detailPanelOpen ?? false;

  @override
  bool updateShouldNotify(ShellInsets old) =>
      old.padding != padding ||
      old.topBar != topBar ||
      old.detailPanelOpen != detailPanelOpen;
}

/// 把 [context] 那一塊捲到頁面上看得到的地方：讓出浮在頁面上的側欄、頂列與
/// 播放列（[ShellInsets]），已經看得到就不動。框架自己的捲動
/// （[Scrollable.ensureVisible]）不知道畫面邊緣蓋著這些東西。
///
/// [rect] 是 [context] 裡面的一塊；null 是整塊。[context] 是清單（sliver）時
/// 可以指定還沒建出來的一列，座標從清單的開頭算。
void revealInPage(BuildContext context, {Rect? rect}) {
  for (final (position, to) in _scrollsToReveal(context, rect)) {
    position.jumpTo(to);
  }
}

/// [context] 那一塊不用捲就整塊看得到（[revealInPage] 不會動）。
bool isInSight(BuildContext context) => _scrollsToReveal(context, null).isEmpty;

/// 要看到 [context] 裡的 [rect]，哪些捲動區要捲到哪裡；不用動的不列。
List<(ScrollPosition, double)> _scrollsToReveal(
  BuildContext context,
  Rect? rect,
) {
  final page = ShellInsets.of(context);
  final bar = ShellInsets.topBarOf(context);
  final target = context.findRenderObject()!;
  final scrolls = <(ScrollPosition, double)>[];
  var viewport = RenderAbstractViewport.maybeOf(target);
  var scroll = Scrollable.maybeOf(context);
  while (viewport != null && scroll != null) {
    final (before, after) = switch (axisDirectionToAxis(scroll.axisDirection)) {
      // 頂列底下還有 24 高的淡出（`home_page.dart` 的 `.edge-top`）。
      Axis.vertical => (bar.top + bar.height + 24, page.bottom),
      Axis.horizontal => (page.left, page.right),
    };
    final position = scroll.position;
    final last =
        viewport.getOffsetToReveal(target, 0, rect: rect).offset - before;
    final first =
        viewport.getOffsetToReveal(target, 1, rect: rect).offset + after;
    // 放不下時先顧開頭。
    final to = math
        .min(last, math.max(first, position.pixels))
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (to != position.pixels) scrolls.add((position, to));
    viewport = RenderAbstractViewport.maybeOf(viewport.parent);
    scroll = Scrollable.maybeOf(scroll.context);
  }
  return scrolls;
}

/// 使用者用鍵盤（Tab、方向鍵）把焦點移到了 [target]，外殼發的（`AppShell`）。
/// 頁面可以接來把它捲到看得到的地方（[revealInPage]）。切回 App、關掉選單時
/// 框架把焦點還給原來的東西，不會發，畫面才留在使用者捲到的地方。
class FocusMovedNotification extends Notification {
  const FocusMovedNotification(this.target);

  final BuildContext target;

  /// 焦點換過去之後，從它現在在的地方發。
  static void dispatchFromFocus() {
    if (FocusManager.instance.primaryFocus?.context case final context?) {
      FocusMovedNotification(context).dispatch(context);
    }
  }
}

/// 外殼裡的一頁：大標題，下面接著 [children]，整頁一起捲動；沒有內容時
/// [empty] 是接在大標題後面的空狀態（`EmptyState`，一個 sliver）。
class ShellPage extends StatelessWidget {
  const ShellPage({
    super.key,
    required this.title,
    this.children = const [],
    this.empty,
  });

  final String title;
  final List<Widget> children;
  final Widget? empty;

  @override
  Widget build(BuildContext context) {
    final padding = ShellInsets.of(context);
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: padding.copyWith(bottom: 0),
          sliver: SliverList.list(
            children: [
              Semantics(
                header: true,
                child: Text(title, style: context.fmpText.large),
              ),
              const SizedBox(height: FmpSpace.s4),
              ...children,
            ],
          ),
        ),
        // 和佇列、搜尋頁一樣在整個內容區置中，換頁時圖示不左右移。
        ?empty,
        SliverToBoxAdapter(child: SizedBox(height: padding.bottom)),
      ],
    );
  }
}

/// 頁面自己的頂列（[ShellInsets.topBarOf] 的位置）：包住頂列上的控制項。
/// 桌面的頂端是拖動視窗的區域，那裡只有落在這塊裡、真的點到控制項的點擊會
/// 進頁面（[ShellTopStripGate]）；頂列的空白處與底下捲過去的內容都交給拖動區。
class ShellTopBarArea extends SingleChildRenderObjectWidget {
  const ShellTopBarArea({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTopBarArea();
}

class _RenderTopBarArea extends RenderProxyBox {}

/// 包住外殼的內容區：離頂 [height] 以內，只有點到 [ShellTopBarArea] 裡的
/// 控制項才往下傳，其他的不算點到內容，交給外面的拖動區（`WindowDragArea`）。
/// 不畫自己的標題列的平台（手機、平板）不擋。
class ShellTopStripGate extends SingleChildRenderObjectWidget {
  const ShellTopStripGate({super.key, required this.height, super.child});

  final double height;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderShellTopStripGate(height);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderShellTopStripGate renderObject,
  ) => renderObject.height = height;
}

class RenderShellTopStripGate extends RenderProxyBox {
  RenderShellTopStripGate(this.height);

  double height;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (position.dy >= height || child == null) {
      return super.hitTestChildren(result, position: position);
    }
    // 先試點一次：沒點到頂列的控制項就整個不算。
    final probe = BoxHitTestResult();
    if (!child!.hitTest(probe, position: position) ||
        !probe.path.any((entry) => entry.target is _RenderTopBarArea)) {
      return false;
    }
    return super.hitTestChildren(result, position: position);
  }
}
