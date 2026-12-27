import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/phone_sized_window.dart';
import 'package:material_ui/material_ui.dart';

/// 桌面視窗縮到手機寬時，頂端讓給紅綠燈或視窗鈕。
void main() {
  Future<double> topInsetAt(WidgetTester tester, double width) async {
    late double top;
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(size: Size(width, 800)),
        child: PhoneSizedWindow(
          child: Builder(
            builder: (context) {
              top = MediaQuery.viewPaddingOf(context).top;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return top;
  }

  testWidgets(
    'leaves room for the window buttons only at phone width',
    (tester) async {
      final macOS = defaultTargetPlatform == TargetPlatform.macOS;
      expect(await topInsetAt(tester, 390), macOS ? 40 : 32);
      expect(await topInsetAt(tester, 720), 0);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'changes nothing on a phone',
    (tester) async => expect(await topInsetAt(tester, 390), 0),
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
