import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/acceptance/world.dart';
import '../support/no_network.dart';

/// 斷網驗收用的假 CDN（`integration_test/acceptance/world.dart`）：網路回來後，
/// 播放器丟掉的那條連線不能把額度帶走，留著的照樣受限。
void main() {
  installNoNetworkGuard(allowLoopback: true);

  late Song song;
  late World world;
  late HttpClient client;

  setUp(() async {
    song = Song('BV1ab411c7z1', 180)
      ..bytesPerSecond = 3000
      ..burst = 40000;
    world = await World.serve([song]);
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await world.close();
  });

  Future<Uri> address() async {
    final reply = await world.send(
      Uri.parse('https://api.test/x/player/playurl?bvid=${song.id}'),
      const {},
    );
    final body = jsonDecode(reply.body) as Map<String, Object?>;
    final dash = (body['data']! as Map)['dash'] as Map;
    return Uri.parse(
      ((dash['audio'] as List).last as Map)['baseUrl'] as String,
    );
  }

  /// 從 [from] 讀，一秒內拿到多少；讀到 [leaveAfter] 就走。
  Future<int> readsInASecond(Uri url, int from, {int? leaveAfter}) async {
    final request = await client.getUrl(url);
    request.headers
      ..set('referer', 'https://www.bilibili.com')
      ..set('user-agent', 'Mozilla/5.0')
      ..set('range', 'bytes=$from-');
    final response = await request.close();
    var got = 0;
    final done = Completer<void>();
    final body = response.listen((chunk) {
      got += chunk.length;
      if (leaveAfter != null && got >= leaveAfter && !done.isCompleted) {
        done.complete();
      }
    }, onError: (Object _) {});
    await Future.any([
      done.future,
      Future<void>.delayed(const Duration(seconds: 1)),
    ]);
    unawaited(body.cancel());
    if (leaveAfter != null) request.abort();
    return got;
  }

  test(
    'once back, a dropped connection does not use up the allowance',
    () async {
      final url = await address();
      world
        ..disconnect(Outage.refused)
        ..reconnect();
      // 播放器從開頭開檔，讀到一點就跳到中間：另開一條，丟掉這條。
      await readsInASecond(url, 0, leaveAfter: 1);
      expect(await readsInASecond(url, 46624), greaterThan(60000));
    },
  );

  test('once back, a connection that is kept is still limited', () async {
    final url = await address();
    world
      ..disconnect(Outage.refused)
      ..reconnect();
    expect(await readsInASecond(url, 0), inInclusiveRange(80000, 100000));
  });

  test('before any outage a dropped connection gives nothing back', () async {
    final url = await address();
    await readsInASecond(url, 0, leaveAfter: 1);
    expect(await readsInASecond(url, 46624), lessThan(10000));
  });
}
