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

/// 一小時的 YouTube 影片在這個平台真的音訊後端上：網址過期了換一條、從同一個
/// 位置接著播；播到一半被 CDN 擋掉時停在那首並說明，按下一首播得了別的音源
/// （決定 0160）。
///
/// 零聯網：插件的請求重播假的回應，串流指向本機的 [LocalAudioServer]。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  installNoNetworkGuard(allowLoopback: true);

  const video = Track(
    ref: TrackRef(pluginId: 'youtube', trackId: 'hour0000001'),
    title: '一小時的影片',
    author: '頻道',
    duration: Duration(hours: 1),
  );
  const other = Track(
    ref: TrackRef(pluginId: 'bilibili', trackId: 'BV1it411c7mD'),
    title: '別的音源的歌',
    author: '作者',
    duration: Duration(hours: 1),
  );

  testWidgets('an expired URL is replaced where it was; a blocked one stops '
      'there, and the next source still plays', (tester) async {
    final logDir = Directory.systemTemp.createTempSync('fmp_it_youtube_');
    final log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    final file = FragmentedMp4(fragments: 720);
    // 過期的網址與擋掉以後的 YouTube 網址都回 403。
    var blocked = false;
    int seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
    final cdn = (await tester.runAsync(
      () => LocalAudioServer.start(
        body: file.bytes,
        contentType: ContentType('audio', 'mp4'),
        name: 'audio.m4a',
        refuse: (url) => switch (url.queryParameters['expire']) {
          null => false,
          final expire =>
            blocked || int.parse(expire) <= seconds(DateTime.now()),
        },
      ),
    ))!;
    // 第一條再 4 秒就「快過期」，宿主在用它之前要先換；之後的 6 小時。
    var asked = 0;
    final http = FakeHttp((request) {
      final url = switch (request.uri.path) {
        '/youtubei/v1/player' => cdn.url(
          query:
              'n=${++asked}&ip=192.0.2.1&expire=${seconds(DateTime.now().add(asked == 1 ? refreshBeforeExpiry + const Duration(seconds: 4) : const Duration(hours: 6)))}',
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
    final backend = createAudioBackend(log);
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
    await until('starts', () => soundsAfter(video, const Duration(seconds: 5)));
    expect(asked, 1);

    // 第一條已經快過期：跳到還沒抓過的地方，換一條接著播。
    const middle = Duration(minutes: 30);
    await container.read(playbackProvider.notifier).seek(middle);
    await until(
      'goes on after the URL expired',
      () => soundsAfter(video, middle + const Duration(seconds: 1)),
    );
    expect(asked, 2);
    expect(cdn.requests.where((r) => r.query.startsWith('n=2')), isNotEmpty);
    expect(container.read(playbackFailureProvider), isNull);

    // YouTube 擋掉了：再問一次還是同一種網址，就停在這首。
    blocked = true;
    const later = Duration(minutes: 50);
    // 不等它：串流壞在跳轉的途中，播放器不會回報跳完了。
    unawaited(container.read(playbackProvider.notifier).seek(later));
    await until('stops', () => playing()?.status == PlaybackStatus.failed);
    await until(
      'says so',
      () => find
          .text(t.toast.playback.sourceBlocked(source: 'YouTube'))
          .evaluate()
          .isNotEmpty,
    );
    expect(asked, 3, reason: 'asks once more, never again');
    expect(playing()!.track, video);
    expect(container.read(queueProvider).current?.track, video);
    expect(
      container.read(playbackFailureProvider)?.outcome,
      FailureOutcome.stayed,
    );

    await container.read(queueProvider.notifier).next();
    await until(
      'the other source plays',
      () => soundsAfter(other, const Duration(seconds: 1)),
    );
    expect(asked, 3);

    final text = File('${logDir.path}/${Log.fileName}').readAsStringSync();
    expect(text, contains('failed with source_blocked'));
    expect(text, isNot(contains('192.0.2.1')));
  });
}

Map<String, String> _range(ByteRange range) => {
  'start': '$range'.split('-').first,
  'end': '$range'.split('-').last,
};
