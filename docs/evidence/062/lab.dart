// 票 062 的試驗入口（macOS）：票 076 的那支（假資料、不聯網、不出聲、視窗幾乎透明、
// 不搶前景）再加這張票要的指令，在 http://127.0.0.1:47992/<指令>。
import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:fmp/app/router.dart';
import 'package:fmp/playback/volume.dart';
import 'package:fmp/ui/now_playing/volume_button.dart';
import 'package:go_router/go_router.dart';

import '../076/menu_lab.dart' as lab;

Future<void> main() async {
  await lab.main();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 47992);
  await for (final request in server) {
    try {
      request.response.write('${await command(request.uri)}\n');
    } on Object catch (e, s) {
      request.response.write('ERROR $e\n$s');
    }
    await request.response.close();
  }
}

Future<Object> command(Uri uri) async {
  final q = uri.queryParameters;
  switch (uri.path) {
    case '/volume':
      await lab.container
          .read(volumeProvider.notifier)
          .set(Volume(double.parse(q['v']!), muted: q['muted'] == '1'));
    case '/player':
      unawaited(
        GoRouter.of(lab.all((e) => e.widget is VolumeButton).first)
            .push(playerPath),
      );
      await lab.wait(1000);
    case '/slider':
      // 看得到的滑桿在哪裡；沒有是空的。
      return [
        for (final e in lab.all(
          (e) => e.widget is VolumeSlider || e.widget is VolumeEdge,
        ))
          if (e.renderObject case final RenderBox box)
            [
              box.localToGlobal(Offset.zero).dx,
              box.localToGlobal(Offset.zero).dy,
              box.size.width,
              box.size.height,
            ].map((v) => v.toStringAsFixed(1)).join(' '),
      ];
    case '/hover-volume':
      final box =
          lab.all((e) => e.widget is VolumeButton).last.renderObject!
              as RenderBox;
      // 按鈕本身，不含浮層。
      lab.hover(box.localToGlobal(box.size.centerRight(const Offset(-16, 0))));
    default:
      return 'unknown ${uri.path}';
  }
  await lab.settle();
  return 'ok';
}
