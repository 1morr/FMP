// 有網路延遲的假 CDN（另開行程）：新連線的第一個請求多等 200 毫秒（DNS、TCP、
// TLS），每個請求等 60 毫秒，支援 keep-alive。/log 回傳並清空請求紀錄。在 app/ 裡跑：
//   dart --packages=.dart_tool/package_config.json ../docs/evidence/060/after/latency_cdn.dart <埠>
import 'dart:io';

import '../../../../app/test/support/fragmented_mp4.dart';

Future<void> main(List<String> args) async {
  final body = FragmentedMp4(fragments: 2160).bytes;
  final index = FragmentedMp4(fragments: 2160).segmentBase;
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, int.parse(args.first));
  server.idleTimeout = const Duration(seconds: 60);
  print('init ${index.initialization} index ${index.index}');
  final watch = Stopwatch()..start();
  final seen = <int>{};
  final log = <String>[];
  server.listen((r) async {
    if (r.uri.path == '/log') {
      r.response.write(log.join('\n'));
      log.clear();
      watch.reset();
      return r.response.close();
    }
    final port = r.connectionInfo!.remotePort;
    final fresh = seen.add(port);
    final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(r.headers.value('range') ?? 'bytes=0-')!;
    final at = int.parse(m[1]!);
    final asked = int.tryParse(m[2]!) ?? body.length - 1;
    final end = asked < body.length ? asked : body.length - 1;
    log.add('${watch.elapsedMilliseconds}ms ${r.uri.path} $at-$end ${fresh ? 'NEW' : 'reuse'} $port');
    await Future<void>.delayed(Duration(milliseconds: fresh ? 260 : 60));
    r.response
      ..statusCode = 206
      ..contentLength = end - at + 1
      ..headers.set('content-range', 'bytes $at-$end/${body.length}')
      ..headers.set('content-type', 'video/mp4')
      ..add(body.sublist(at, end + 1));
    try {
      await r.response.close();
    } catch (_) {}
  });
}
