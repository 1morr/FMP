// ISSUES 83 的前後對照：真的主題與元件，在 Windows 的 Flutter 引擎上畫，不開視窗。
// 重跑見 README.md。環境變數 FMP_FONTS_OUT 是圖存到哪個資料夾。
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/filter_chip_button.dart';
import 'package:fmp/ui/common/fmp_button.dart';
import 'package:material_ui/material_ui.dart';

const _titles = [
  '音樂影片排行榜 這個音源暫時給不了排行榜。',
  '皇家蓝(ft. Rapeter) 还没顾好我自己，怎样好好照顾妳',
  '夜に駆ける アイドル 残響散歌 24hours',
  '사랑해요 (Love) 重試 聽不到',
];

Widget _page(String label, ThemeData theme, GlobalKey key) => RepaintBoundary(
  key: key,
  child: Material(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          const Text(
            'YouTube 音樂影片排行榜',
            style: TextStyle(fontSize: 29, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Row(
            spacing: 8,
            children: [
              FmpButton(label: '重試', onTap: () {}),
              for (final (name, on) in [('音樂影片排行榜', true), ('熱歌榜', false)])
                FilterChipButton(
                  label: name,
                  on: on,
                  table: true,
                  onTap: () {},
                ),
            ],
          ),
          for (final weight in [400, 500, 600, 700])
            for (final title in _titles)
              Text(
                '$weight  $title',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight(weight)),
              ),
        ],
      ),
    ),
  ),
);

Future<void> main() async {
  ReceivePort().listen((_) {}); // 不然 flutter_tester 以為跑完了。
  try {
    final out = Platform.environment['FMP_FONTS_OUT']!;
    final after = buildTheme(
      brightness: Brightness.dark,
      density: Density.pointer,
    );
    final before = after.copyWith(
      textTheme: after.textTheme.apply(
        fontFamily: 'Segoe UI',
        fontFamilyFallback: [],
      ),
    );
    for (final locale in const [
      Locale('zh', 'TW'),
      Locale('zh', 'CN'),
      Locale('en'),
    ]) {
      for (final (name, theme) in [('before', before), ('after', after)]) {
        final key = GlobalKey();
        runApp(
          MaterialApp(
            key: UniqueKey(),
            debugShowCheckedModeBanner: false,
            theme: theme,
            locale: locale,
            supportedLocales: [locale],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Align(
              alignment: Alignment.topLeft,
              child: _page('$name $locale', theme, key),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 700));
        final box = key.currentContext!.findRenderObject()!;
        // 擁有者的螢幕是 125%。
        final image = await (box as RenderRepaintBoundary).toImage(
          pixelRatio: 1.25,
        );
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name-$locale.png')
            .writeAsBytesSync(png!.buffer.asUint8List());
      }
    }
    exit(0);
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exit(1);
  }
}
