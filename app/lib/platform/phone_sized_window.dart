import 'package:flutter/widgets.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/traffic_lights.dart';
import 'package:fmp/platform/window_chrome.dart';
import 'package:fmp/platform/window_drag.dart';

/// 桌面的視窗縮到手機寬時，把視窗頂端那條當成手機的狀態列：內容從它底下
/// 開始，不壓到紅綠燈與視窗鈕，按住可以拖動視窗。其他情況只放 [child]。
class PhoneSizedWindow extends StatelessWidget {
  const PhoneSizedWindow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final top =
        WindowChrome.drawsTitleBar &&
            WidthClass.of(media.size.width) == WidthClass.narrow
        ? WindowChrome.phoneTopInset(
            trafficLights: TrafficLights.insetOf(context),
          )
        : 0.0;
    // 寬窄之間元件樹不變，拖過斷點時頁面的狀態才留得住。
    return WindowDragArea(
      height: top,
      child: MediaQuery(
        data: media.copyWith(
          padding: media.padding.copyWith(top: media.padding.top + top),
          viewPadding: media.viewPadding.copyWith(
            top: media.viewPadding.top + top,
          ),
        ),
        child: child,
      ),
    );
  }
}
