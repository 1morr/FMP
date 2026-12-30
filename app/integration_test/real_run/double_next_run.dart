import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:integration_test/integration_test.dart';

import '../acceptance/world.dart';
import 'network_app.dart';

/// ISSUES 60：下一首已經準備好，連按兩次下一首（手點畫面上的鈕）。出聲的不能是
/// 畫面以外的那首；兩下隔多久、斷網與否都量，數字印在輸出裡。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('next pressed twice', (tester) async {
    final app = await NetworkApp.open(tester, fresh: true);
    final run = app.run;
    final container = app.container;
    final queue = container.read(queueProvider.notifier);
    final backend = container.read(audioBackendProvider);
    await queue.add([for (var i = 0; i < 3; i++) NetworkApp.track(i)]);
    // CDN 不限速：播著的和下一首的開頭都抓好了，斷網也出得了聲。
    for (final (:song, title: _) in NetworkApp.songs) {
      song
        ..bytesPerSecond = null
        ..burst = null;
    }
    // 真的音源要一點時間才回答。
    NetworkApp.songs[2].song.apiDelay = const Duration(milliseconds: 800);
    final next = find.byTooltip(t.nowPlaying.next).first;

    final wrong = <String, int>{};
    for (final offline in [true, false]) {
      for (final gap in [0, 20, 40, 100]) {
        app.world.expire(); // 上一輪問過的網址不能再用：第三首要重新問。
        await queue.playAt(0);
        await app.sounding();
        await run.wait(const Duration(seconds: 4)); // 下一首準備好。
        final prepared = NetworkApp.songs[1].song.resolves;
        if (offline) app.world.disconnect(Outage.silent);

        // 後端每變一次記一筆：出聲的是不是畫面上那條串流。
        final watch = Stopwatch()..start();
        final changes = <String>[];
        var strayed = 0;
        int? since;
        void note(AudioBackendState heard) {
          final now = watch.elapsedMilliseconds;
          final shown = identical(
            heard.stream,
            container.read(playbackProvider)?.stream,
          );
          final line =
              '${heard.status.name}${heard.playing ? ' playing' : ''}'
              '${shown ? '' : ' (not on screen)'}';
          if (changes.isEmpty || !changes.last.endsWith(': $line')) {
            changes.add('$now: $line');
          }
          if (since case final from?) strayed += now - from;
          final sounding =
              heard.playing && heard.status == AudioBackendStatus.ready;
          since = sounding && !shown ? now : null;
        }

        final heard = backend.states.listen(note);
        await tester.tap(next);
        if (gap > 0) {
          await tester.runAsync(
            () => Future<void>.delayed(Duration(milliseconds: gap)),
          );
        }
        await tester.tap(next);
        await run.wait(const Duration(seconds: 8));
        note(backend.state);
        await heard.cancel();
        final name = '${offline ? 'offline' : 'online'}, $gap ms apart';
        wrong[name] = strayed;
        app
          ..say(
            '$name: the wrong song sounded for $strayed ms '
            '(the second was asked for $prepared times before)',
          )
          ..say('  ${changes.join(' | ')}');
        expect(app.playback.track.title, '丙歌');
        if (gap == 0) await run.step('${offline ? 'offline' : 'online'}-twice');
        if (offline) {
          app.world.reconnect();
          await app.until(
            () => app.playback.status == PlaybackStatus.playing,
            'the third song plays once the network is back',
          );
        }
      }
    }
    expect(wrong.values.where((ms) => ms > 300), isEmpty, reason: '$wrong');
  }, timeout: const Timeout(Duration(minutes: 6)));
}
