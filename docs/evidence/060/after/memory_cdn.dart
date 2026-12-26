// 14 小時的假 B 站音訊軌，另開行程提供（檔案不算進 App 的記憶體）。在 app/ 裡跑：
//   dart run ../docs/evidence/060/after/memory_cdn.dart <埠>
// 每 5 秒一段、每段墊到約 160 KB（256 kbps），整檔約 1.6 GB，內容現算不存。
import 'dart:io';
import 'dart:typed_data';

import '../../../../app/test/support/fragmented_mp4.dart';

Future<void> main(List<String> args) async {
  const fragments = 10080, pad = 150 * 1024;
  final one = FragmentedMp4(fragments: 1);
  final initEnd = one.segmentBase.index.first;
  final init = one.bytes.sublist(0, initEnd);
  final fragment = one.bytes.sublist(one.segmentBase.index.last + 1);
  // mdat 是最後一個 box：在後面接一個 free box 墊大小。
  final free = Uint8List(pad);
  ByteData.sublistView(free).setUint32(0, pad);
  free.setRange(4, 8, 'free'.codeUnits);
  final size = fragment.length + pad;
  final tfdt = _indexOf(fragment, 'tfdt') + 8, mfhd = _indexOf(fragment, 'mfhd') + 8;
  final v1 = fragment[_indexOf(fragment, 'tfdt') + 4] == 1;
  final old = ByteData.sublistView(one.bytes, initEnd);
  final timescale = old.getUint32(16);
  final ticks = old.getUint32(44);
  final sidx = sidxBox(
    timescale: timescale,
    sizes: List.filled(fragments, size),
    durations: List.filled(fragments, ticks),
  );
  final head = Uint8List.fromList([...init, ...sidx]);
  final total = head.length + size * fragments;
  Uint8List part(int i) {
    final f = Uint8List.fromList(fragment);
    final d = ByteData.sublistView(f);
    d.setUint32(mfhd, i + 1);
    v1 ? d.setUint64(tfdt, i * ticks) : d.setUint32(tfdt, i * ticks);
    return Uint8List.fromList([...f, ...free]);
  }

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, int.parse(args.first));
  print('total $total init 0-${initEnd - 1} index $initEnd-${head.length - 1}');
  var sent = 0;
  await for (final r in server) {
    if (r.uri.path == '/sent') {
      r.response.write('$sent');
      await r.response.close();
      continue;
    }
    final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(r.headers.value('range') ?? 'bytes=0-')!;
    var at = int.parse(m[1]!);
    final asked = int.tryParse(m[2]!) ?? total - 1;
    final end = asked < total ? asked : total - 1;
    r.response
      ..statusCode = 206
      ..contentLength = end - at + 1
      ..headers.set('content-range', 'bytes $at-$end/$total')
      ..headers.set('content-type', 'video/mp4');
    () async {
      final socket = await r.response.detachSocket();
      var gone = false;
      socket.listen((_) {}, onDone: () => gone = true, onError: (_) => gone = true);
      try {
        while (at <= end && !gone) {
          final Uint8List block;
          final int offset;
          if (at < head.length) {
            block = head;
            offset = at;
          } else {
            final i = (at - head.length) ~/ size;
            block = part(i);
            offset = (at - head.length) % size;
          }
          final n = (block.length - offset).clamp(0, end - at + 1);
          socket.add(Uint8List.sublistView(block, offset, offset + n));
          await socket.flush();
          at += n;
          sent += n;
        }
        await socket.close();
      } catch (_) {}
      socket.destroy();
    }();
  }
}

int _indexOf(Uint8List b, String type) {
  final t = type.codeUnits;
  for (var i = 0; i + 4 <= b.length; i++) {
    if (b[i] == t[0] && b[i + 1] == t[1] && b[i + 2] == t[2] && b[i + 3] == t[3]) return i;
  }
  throw StateError('no $type');
}
