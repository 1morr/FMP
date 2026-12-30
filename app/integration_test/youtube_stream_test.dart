import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/fake_http.dart';
import '../test/support/fragmented_mp4.dart';
import '../test/support/local_audio_server.dart';
import '../test/support/no_network.dart';

/// 三小時的 YouTube 影片在這個平台真的音訊後端上：網址過期了換一條、從同一個
/// 位置接著播；播到一半一條網址被 CDN 拒絕也是，換來的又被拒絕就停在那首並說明，
/// 再按播放可以重試，按下一首播得了別的音源（決定 0160）。
///
/// 零聯網：插件的請求重播假的回應，串流指向本機的 [LocalAudioServer]。
///
/// 不和真的時間賽跑：有效期與「一分鐘內」都看測試自己撥的時鐘；假 CDN 限速，
/// 播放器在一步的時限（30 秒）內最多先抓 45 分鐘，所以每次跳一小時左右都一定要向
/// CDN 要新的。`--dart-define=FMP_CDN_DELAY_MS=25` 讓假 CDN 每個請求慢一點，結果要
/// 一樣。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  installNoNetworkGuard(allowLoopback: true);

  const video = Track(
    ref: TrackRef(pluginId: 'youtube', trackId: 'long0000001'),
    title: '三小時的影片',
    author: '頻道',
    duration: Duration(hours: 3),
  );
  const other = Track(
    ref: TrackRef(pluginId: 'bilibili', trackId: 'BV1it411c7mD'),
    title: '別的音源的歌',
    author: '作者',
    duration: Duration(hours: 3),
  );

  testWidgets('an expired URL is replaced where it was; a blocked one stops '
      'there, and the next source still plays', (tester) async {
    final logDir = Directory.systemTemp.createTempSync('fmp_it_youtube_');
    final log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    final file = FragmentedMp4(fragments: 3 * 720);
    // 過期的網址與 [refused] 裡的第幾條 YouTube 網址都回 403。
    final refused = <String>{};
    int seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
    var now = DateTime.now();
    final cdn = (await tester.runAsync(
      () => LocalAudioServer.start(
        body: file.bytes,
        contentType: ContentType('audio', 'mp4'),
        name: 'audio.m4a',
        // 一小時的檔約 8 MB：45 分鐘要 30 秒。
        bytesPerSecond: file.bytes.length ~/ 3 * 45 ~/ 60 ~/ 30,
        delay: const Duration(
          milliseconds: int.fromEnvironment('FMP_CDN_DELAY_MS'),
        ),
        refuse: (url) => switch (url.queryParameters['expire']) {
          null => false,
          final expire =>
            refused.contains(url.queryParameters['n']) ||
                int.parse(expire) <= seconds(now),
        },
      ),
    ))!;
    const validFor = Duration(hours: 6);
    var asked = 0;
    final http = FakeHttp((request) {
      final url = switch (request.uri.path) {
        '/youtubei/v1/player' => cdn.url(
          query:
              'n=${++asked}&ip=192.0.2.1&expire=${seconds(now.add(validFor))}',
        ),
        _ => cdn.url(query: 'deadline=4102444800'),
      };
      return switch (request.uri.path) {
        '/youtubei/v1/player' => FakeResponse.json({
          'playabilityStatus': {'status': 'OK'},
          'streamingData': {
            'adaptiveFormats': [
              {
                'url': '$url',
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 130000,
                'initRange': _range(file.segmentBase.initialization),
                'indexRange': _range(file.segmentBase.index),
              },
            ],
          },
        }),
        '/x/player/pagelist' => FakeResponse.json({
          'code': 0,
          'data': [
            {'cid': 1, 'page': 1},
          ],
        }),
        '/x/player/playurl' => FakeResponse.json({
          'code': 0,
          'data': {
            'dash': {
              'audio': [
                {
                  'baseUrl': '$url',
                  'bandwidth': 130000,
                  'codecs': 'mp4a.40.2',
                  'SegmentBase': {
                    'Initialization': '${file.segmentBase.initialization}',
                    'indexRange': '${file.segmentBase.index}',
                  },
                },
              ],
            },
          },
        }),
        _ => const FakeResponse(404),
      };
    });
    final host = PluginHost(
      bundles: await loadBundledPlugins(rootBundle),
      log: log,
      httpAdapter: http,
      allowLoopbackMedia: true,
    );
    final backend = createAudioBackend(log, now: () => now);
    addTearDown(() async {
      // 先停播放器再關伺服器；只有這一個播放器（事實 W5）。
      await tester.runAsync(() async {
        await backend.dispose();
        await cdn.close();
        await host.close();
        await log.close();
      });
      logDir.deleteSync(recursive: true);
    });

    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    addTearDown(
      () => LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale),
    );
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          pluginHostProvider.overrideWith((_) => host),
          audioBackendProvider.overrideWithValue(backend),
          playbackClockProvider.overrideWithValue(() => now),
        ],
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    PlaybackState? playing() => container.read(playbackProvider);
    Future<void> until(String what, bool Function() done) async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (!done() && DateTime.now().isBefore(deadline)) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
      }
      expect(done(), isTrue, reason: '$what: ${playing()}');
    }

    bool soundsAfter(Track track, Duration position) =>
        playing()?.track == track &&
        playing()?.status == PlaybackStatus.playing &&
        playing()!.position > position;

    await container.read(queueProvider.notifier).add([video, other]);
    await until('starts', () => soundsAfter(video, const Duration(seconds: 1)));
    expect(asked, 1);

    // 第一條快過期了：跳到還沒抓過的地方，換一條接著播。
    now = now.add(validFor - refreshBeforeExpiry + const Duration(seconds: 1));
    const middle = Duration(hours: 1);
    await container.read(playbackProvider.notifier).seek(middle);
    await until(
      'goes on after the URL expired',
      () => soundsAfter(video, middle + const Duration(seconds: 1)),
    );
    expect(asked, 2);
    expect(cdn.requests.where((r) => r.query.startsWith('n=2')), isNotEmpty);
    expect(container.read(playbackFailureProvider), isNull);

    // 這一條被拒絕：換一條接著播，看不出來。
    final player = container.read(playbackProvider.notifier);
    refused.add('2');
    const later = Duration(hours: 2);
    await player.seek(later);
    await until(
      'goes on after one URL was refused',
      () => soundsAfter(video, later + const Duration(seconds: 1)),
    );
    expect(asked, 3);
    expect(cdn.requests.where((r) => r.query.startsWith('n=3')), isNotEmpty);
    expect(container.read(playbackFailureProvider), isNull);

    // 換來的又被拒絕：YouTube 擋掉了，停在這首，不再問。
    refused.add('3');
    const last = Duration(hours: 2, minutes: 50);
    // 不等它：串流壞在跳轉的途中，播放器不會回報跳完了。
    unawaited(player.seek(last));
    await until('stops', () => playing()?.status == PlaybackStatus.failed);
    await until(
      'says so',
      () => find
          .text(t.toast.playback.sourceBlocked(source: 'YouTube'))
          .evaluate()
          .isNotEmpty,
    );
    expect(asked, 3, reason: 'one more URL was enough to know');
    expect(playing()!.track, video);
    expect(container.read(queueProvider).current?.track, video);
    expect(
      container.read(playbackFailureProvider)?.outcome,
      FailureOutcome.stayed,
    );

    // 使用者再按播放就重新問一次，從停下的地方接著播。
    await player.resume();
    await until(
      'plays again when asked to',
      () => soundsAfter(video, last + const Duration(seconds: 1)),
    );
    expect(asked, 4);

    await container.read(queueProvider.notifier).next();
    await until(
      'the other source plays',
      () => soundsAfter(other, const Duration(seconds: 1)),
    );
    expect(asked, 4);

    final text = File('${logDir.path}/${Log.fileName}').readAsStringSync();
    expect(text, contains('Playback failed: SourceBlocked'));
    expect(text, isNot(contains('192.0.2.1')));
  });
}

Map<String, String> _range(ByteRange range) => {
  'start': '$range'.split('-').first,
  'end': '$range'.split('-').last,
};
