// 開真的 App（假 B 站、本機 CDN、真的播放器）：重開後還原、臨時播放回佇列、
// 隨機與循環、系統媒體鍵。放到 app/integration_test/entry_run.dart 再跑；
// Android 的媒體鍵由 entry_android.sh 看著輸出送。
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/platform/media_controls.dart';
import 'package:fmp/playback/media_controls.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/fake_http.dart';
import '../test/support/local_audio_server.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('restore, temporary play and media keys', (tester) async {
    // ignore: avoid_print
    void say(String s) => print('MEASURE $s');
    Track track(String id, String title) => Track(
      ref: TrackRef(pluginId: 'bilibili', trackId: id),
      title: title,
      author: '測試作者',
      duration: const Duration(seconds: 180),
    );
    final a = track('BV1it411c7mD', '第一首');
    final b = track('BV1it411c7mE', '第二首');
    final c = track('BV1it411c7mF', '第三首');
    final log = await Log.open(Directory.systemTemp.createTempSync('fmp_entry_'), minimumLevel: LogLevel.debug);
    final cdn = (await tester.runAsync(
      () => LocalAudioServer.start(
        length: const Duration(seconds: 180),
        requiredHeaders: {'Referer': 'https://www.bilibili.com'},
        requireBrowserUserAgent: true,
      ),
    ))!;
    Map<String, Object?> reply(Object? data) => {'code': 0, 'message': '0', 'data': data};
    final http = FakeHttp(
      (request) => switch (request.uri.path) {
        '/x/player/pagelist' => FakeResponse.json(reply([{'cid': 4242, 'page': 1}])),
        '/x/player/playurl' => FakeResponse.json(
          reply({
            'dash': {
              'audio': [
                {'baseUrl': '${cdn.url()}', 'bandwidth': 134695, 'codecs': 'mp4a.40.2'},
              ],
            },
          }),
        ),
        _ => const FakeResponse(404),
      },
    );
    final host = PluginHost(bundles: await loadBundledPlugins(rootBundle), log: log, httpAdapter: http);
    final backend = createAudioBackend(log);
    final controls = await createMediaControls(log, notificationChannelName: 'test');
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          pluginHostProvider.overrideWith((_) => host),
          audioBackendProvider.overrideWithValue(backend),
          mediaControlsProvider.overrideWithValue(controls),
          savedQueueProvider.overrideWithValue(
            SavedQueue(Queue.empty.add([a, b]), const Duration(seconds: 42)),
          ),
        ],
      ),
    );
    await tester.pump();
    final container = ProviderScope.containerOf(tester.element(find.byType(HomePage)));
    PlaybackState now() => container.read(playbackProvider)!;
    Future<void> until(String what, bool Function() ok) async {
      final end = DateTime.now().add(const Duration(seconds: 20));
      while (!ok()) {
        if (DateTime.now().isAfter(end)) fail('$what: ${now()}');
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      say('$what: ${now().track.title} ${now().status.name} ${now().position}');
    }

    bool sounds(Track t, int from) =>
        now().track == t && now().status == PlaybackStatus.playing && now().position > Duration(seconds: from);

    await until('restored', () => now().status == PlaybackStatus.paused && now().position.inSeconds == 42);
    await tester.tap(find.byTooltip(t.nowPlaying.play).first);
    await until('play goes on from there', () => sounds(a, 43));
    expect(now().position, lessThan(const Duration(seconds: 50)));

    final queue = container.read(queueProvider.notifier);
    queue.playTemporarily(c);
    await until('temporary play', () => sounds(c, 1));
    await tester.tap(find.byTooltip(t.nowPlaying.next).first);
    await until('back in the queue, 10 s earlier', () => sounds(a, 33));
    queue.toggleShuffle();
    queue.cycleRepeat();
    await until('shuffle and repeat leave it playing', () => sounds(a, 35));
    queue.toggleShuffle();

    if (Platform.isAndroid) {
      say('KEY pause');
      await until('paused by the media key', () => now().status == PlaybackStatus.paused);
      final at = now().position;
      say('KEY play');
      await until('resumed by the media key', () => sounds(a, at.inSeconds));
      say('KEY next');
      await until('next by the media key', () => sounds(b, 0));
      say('KEY previous');
      await until('previous by the media key', () => sounds(a, 0));
    }
    await tester.runAsync(() async {
      await backend.dispose();
      await cdn.close();
      await host.close();
      await log.close();
    });
  }, timeout: const Timeout(Duration(minutes: 3)));
}
