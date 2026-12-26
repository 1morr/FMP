// 票 068：預載還在交給真的播放器時按下一首。要重跑：複製到
// app/integration_test/preload_race_run.dart，在 app/ 裡
//   dart run tool/device_lock.dart -- flutter test \
//     integration_test/preload_race_run.dart -d macos \
//     --dart-define=FMP_SCRATCH_DATA=fmp-integration-test
// 跑完刪掉。零聯網：兩條 fragmented MP4 在本機伺服器。
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/just_audio_backend.dart';
import 'package:fmp/playback/backends/relay/stream_relay.dart';
import 'package:fmp/playback/backends/relayed_backend.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/fragmented_mp4.dart';
import '../test/support/local_audio_server.dart';
import '../test/support/no_network.dart';

/// 真的 just_audio；只多一件事：[preload] 一叫就通知，好在它做完前插入下一步。
class _Signalling extends JustAudioBackend {
  Completer<void>? handing;

  @override
  Future<void> preload(AudioStream? stream, {RenewStream? renew}) {
    final done = super.preload(stream, renew: renew);
    if (stream != null) {
      handing?.complete();
      handing = null;
    }
    return done;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  installNoNetworkGuard(allowLoopback: true);

  testWidgets('next while the preload is being handed over', (tester) async {
    await tester.runAsync(() async {
      // 第三首用來看清單壞了沒有：第二首接近結尾時，接不接得到它。
      final files = [for (var i = 0; i < 3; i++) FragmentedMp4(fragments: 4)];
      final servers = [
        for (final (i, file) in files.indexed)
          await LocalAudioServer.start(
            body: file.bytes,
            contentType: ContentType('video', 'mp4'),
            name: 'audio$i.m4s',
          ),
      ];
      final results = <String>[];
      for (var round = 1; round <= 5; round++) {
        late _Signalling player;
        final backend = RelayedBackend(
          relay: StreamRelay(hls: true),
          createPlayer: () => player = _Signalling(),
        );
        final streams = [
          for (final (i, server) in servers.indexed)
            AudioStream(url: server.url(), segmentBase: files[i].segmentBase),
        ];
        await backend.load(streams[0]);
        await backend.play();
        await Future<void>.delayed(const Duration(seconds: 1));

        final handing = player.handing = Completer<void>();
        final preloading = backend.preload(streams[1]);
        await handing.future;
        Object? error;
        try {
          await backend.load(streams[1]).timeout(const Duration(seconds: 10));
          await backend.play();
          await preloading.timeout(const Duration(seconds: 10));
        } on Object catch (e) {
          error = e.runtimeType;
        }
        await Future<void>.delayed(const Duration(seconds: 3));
        final s = backend.state;
        final first =
            'round $round: ${s.status.name} playing=${s.playing} '
            'second=${identical(s.stream, streams[1])} '
            'position=${s.position.inMilliseconds}ms error=$error';

        // 和 App 一樣：預載失敗只記下，照常往下播。
        Object? later;
        try {
          await backend
              .preload(streams[2])
              .timeout(const Duration(seconds: 10));
        } on Object catch (e) {
          later = e.runtimeType;
        }
        await Future<void>.delayed(const Duration(seconds: 1));
        await backend
            .seek(files[1].duration - const Duration(seconds: 3))
            .timeout(const Duration(seconds: 10));
        await Future<void>.delayed(const Duration(seconds: 6));
        final t = backend.state;
        results.add(
          '$first; then ${t.status.name} playing=${t.playing} '
          'third=${identical(t.stream, streams[2])} '
          'position=${t.position.inMilliseconds}ms error=$later',
        );
        await backend.dispose();
      }
      for (final server in servers) {
        await server.close();
      }
      // ignore: avoid_print -- 這支的結果就是輸出。
      print(results.join('\n'));
    });
  });
}
