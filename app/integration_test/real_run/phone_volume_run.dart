import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/volume.dart';
import 'package:fmp/ui/now_playing/volume_button.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 手機用機身的按鍵調音量（決定 0149）：首頁、播放頁都沒有喇叭鈕，交給播放器的音量
/// 從第一首到換歌之後都是 100%。
///
///     dart run tool/real_run.dart -d <ios|android> --fake integration_test/real_run/phone_volume_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a phone has no speaker button and plays at full volume', (
    tester,
  ) async {
    late _Volumes volumes;
    final run = await RealRun.launch(
      tester,
      wrapAudioBackend: (backend) => volumes = _Volumes(backend),
    );
    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(find.byTooltip(t.queue.more));
    for (final i in [0, 1]) {
      await tester.tap(find.byTooltip(t.queue.more).at(i));
      await run.waitFor(find.text(t.queue.actions.addToQueue));
      await run.wait(const Duration(seconds: 1));
      await tester.tap(find.text(t.queue.actions.addToQueue));
      await run.wait(const Duration(seconds: 1));
    }
    await run.waitForStatus(PlaybackStatus.playing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    void full(String step) {
      expect(find.byType(VolumeButton), findsNothing, reason: step);
      expect(container.read(volumeProvider), const Volume(1), reason: step);
      expect(volumes.set, isNotEmpty, reason: step);
      expect(volumes.set, everyElement(1), reason: step);
      // ignore: avoid_print -- 證據，存進 output.log。
      print('[volume] $step: no speaker button, gains ${volumes.set}');
    }

    full('playing');
    await run.step('playing');
    await tester.tap(find.byKey(const Key('mini-player')));
    await run.waitFor(find.byType(PlayerPage));
    await run.wait(const Duration(seconds: 1));
    full('player page');
    await run.step('player');
    await tester.runAsync(container.read(queueProvider.notifier).next);
    await run.waitForStatus(PlaybackStatus.playing);
    full('next track');
  });
}

/// 記下收到的音量，其他照原樣交給 [_backend]。
class _Volumes implements AudioBackend {
  _Volumes(this._backend);

  final AudioBackend _backend;
  final set = <double>[];

  @override
  Future<void> setVolume(double gain) {
    set.add(gain);
    return _backend.setVolume(gain);
  }

  @override
  AudioBackendState get state => _backend.state;

  @override
  Stream<AudioBackendState> get states => _backend.states;

  @override
  Future<void> load(AudioStream stream, {RenewStream? renew}) =>
      _backend.load(stream, renew: renew);

  @override
  Future<void> preload(AudioStream? stream, {RenewStream? renew}) =>
      _backend.preload(stream, renew: renew);

  @override
  Future<void> play() => _backend.play();

  @override
  Future<void> pause() => _backend.pause();

  @override
  Future<void> seek(Duration position) => _backend.seek(position);

  @override
  Future<void> dispose() => _backend.dispose();
}
