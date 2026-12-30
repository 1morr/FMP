@Tags(['live'])
library;

import 'dart:io';

import 'package:dio/io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fjs.dart';
import '../support/no_network.dart';

/// YouTube 有沒有又改了：對一首固定的歌解析一次，從頭連續讀過 90 秒的量，再抓
/// 結尾。只抓頭、中、尾三小段會漏掉播到約 60 秒才被 CDN 拒絕的那種（票 079）。
/// 預設跳過，手動執行；一次一個 player 請求，失敗不重試：
///
/// ```sh
/// flutter test --run-skipped --tags live test/plugins/youtube_live_test.dart
/// ```
///
/// 紅了就是 YouTube 擋掉了現在的播放方式：先看 `plugins/youtube/src/clients.ts`
/// 寫的出處有沒有換 client，不要在這裡加重試或換身分（決定 0160）。
void main() {
  test('a whole song is still there for the client we use', () async {
    await loadFjsForTests();
    final logDir = Directory.systemTemp.createTempSync('fmp_youtube_live_');
    final log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    final host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: File('plugins/youtube/manifest.json').readAsStringSync(),
          code: File('plugins/youtube/dist/plugin.js').readAsStringSync(),
        ),
      ],
      log: log,
      httpAdapter: IOHttpClientAdapter(createHttpClient: realHttpClient),
    );
    final client = realHttpClient();
    addTearDown(() async {
      client.close(force: true);
      await host.close();
      await log.close();
      logDir.deleteSync(recursive: true);
    });

    final stream = await host.plugins.single.resolveStream(
      const TrackRef(pluginId: 'youtube', trackId: 'dQw4w9WgXcQ'),
    );
    expect(stream.codec, startsWith('mp4a'));
    expect(stream.segmentBase, isNotNull);

    // 失敗時只說狀態碼與位置，不印網址。
    Future<int> read(int first, int last) async {
      final request = await client.getUrl(stream.url);
      request.headers.set('range', 'bytes=$first-$last');
      final response = await request.close();
      final got = await response.fold(0, (sum, chunk) => sum + chunk.length);
      expect(response.statusCode, 206, reason: 'at byte $first');
      expect(got, last - first + 1, reason: 'at byte $first');
      return int.parse(
        response.headers.value('content-range')!.split('/').last,
      );
    }

    const chunk = 256 * 1024;
    final wanted = stream.bitrate! ~/ 8 * 90;
    var length = 0;
    for (var at = 0; at < wanted; at += chunk) {
      length = await read(at, at + chunk - 1);
    }
    await read(length - chunk, length - 1);
    // ignore: avoid_print -- 手動執行，印出讀了多少給人看。
    print('read $wanted+ of $length bytes from the start, then the end: ok');
  });
}
