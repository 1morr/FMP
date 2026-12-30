import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/just_audio_backend.dart';
// just_audio 帶進來的平台介面：只有測試用它換掉原生那一層，不另列依賴。
// ignore: depend_on_referenced_packages
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

/// [JustAudioBackend] 改原生清單的順序：播放器是真的 just_audio，原生那層是
/// [_FakeNative]。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('loading the stream that is still being added as the preload keeps it '
      'in the native playlist', () async {
    final native = _FakeNative();
    JustAudioPlatform.instance = native;
    final backend = JustAudioBackend();
    addTearDown(backend.dispose);
    final a = AudioStream(url: Uri.parse('http://127.0.0.1:1/a'));
    final b = AudioStream(url: Uri.parse('http://127.0.0.1:1/b'));
    await backend.load(a);

    final adding = native.holdInsert = Completer<void>();
    final preloading = backend.preload(b);
    await native.inserting.future;
    // just_audio 改清單時握著鎖，load 要等加完才換得掉清單：先放行再等。
    final loading = backend.load(b);
    adding.complete();
    await Future.wait([preloading, loading]);

    // 原生端真的開了 b，清單裡也還是它。只看清單不夠：多移掉一項時 just_audio
    // 手上的清單是空的、不叫原生開檔，原生的舊清單移掉 a 之後剛好也剩 b。
    expect(native.player.loads, [
      ['${a.url}'],
      ['${b.url}'],
    ]);
    expect(native.player.playlist, ['${b.url}']);
    expect(identical(backend.state.stream, b), isTrue);
  });

  test('the end of the last stream is not taken for the end of the next one '
      '(ISSUES 26)', () async {
    final native = _FakeNative();
    JustAudioPlatform.instance = native;
    final backend = JustAudioBackend();
    addTearDown(backend.dispose);
    final seen = <AudioBackendState>[];
    final a = AudioStream(url: Uri.parse('http://127.0.0.1:1/a'));
    final b = AudioStream(url: Uri.parse('http://127.0.0.1:1/b'));
    await backend.load(a);
    await backend.play();
    native.player.emit(ProcessingStateMessage.completed);
    await pumpEventQueue();
    expect(backend.state.status, AudioBackendStatus.completed);

    backend.states.listen(seen.add);
    await backend.load(b);
    await pumpEventQueue();
    expect(
      seen.where((s) => s.status == AudioBackendStatus.completed),
      isEmpty,
    );
    expect(identical(backend.state.stream, b), isTrue);
    expect(backend.state.status, AudioBackendStatus.ready);

    // 真的播完的照樣報。
    native.player.emit(ProcessingStateMessage.completed);
    await pumpEventQueue();
    expect(backend.state.status, AudioBackendStatus.completed);
  });
}

class _FakeNative extends JustAudioPlatform {
  late final _FakePlayer player;
  final inserting = Completer<void>();
  Completer<void>? holdInsert;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      player = _FakePlayer(request.id, this);

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async => DisposePlayerResponse();
}

/// 照指令的順序改清單；[_FakeNative.holdInsert] 只扣住「加好了」的回覆。
class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(super.id, this.native);

  final _FakeNative native;

  /// 原生清單裡各項的網址。
  final playlist = <String>[];

  /// 每次開檔時給原生的清單。
  final loads = <List<String>>[];

  String _uri(AudioSourceMessage source) =>
      (source as UriAudioSourceMessage).uri;

  final _events = StreamController<PlaybackEventMessage>.broadcast(sync: true);

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  void emit(
    ProcessingStateMessage state, {
    Duration? duration = const Duration(seconds: 6),
  }) => _events.add(
    PlaybackEventMessage(
      processingState: state,
      updateTime: DateTime.now(),
      updatePosition: Duration.zero,
      bufferedPosition: Duration.zero,
      duration: duration,
      icyMetadata: null,
      currentIndex: 0,
      androidAudioSessionId: null,
    ),
  );

  @override
  Future<PlayResponse> play(PlayRequest request) async => PlayResponse();

  @override
  Future<PauseResponse> pause(PauseRequest request) async => PauseResponse();

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final source =
        request.audioSourceMessage as ConcatenatingAudioSourceMessage;
    playlist
      ..clear()
      ..addAll(source.children.map(_uri));
    loads.add([...playlist]);
    const duration = Duration(seconds: 6);
    // 原生先報開始載入、還不知道長度（AudioPlayer.m 的 load）；just_audio 等到
    // 它離開 loading 才算開好。
    emit(ProcessingStateMessage.loading, duration: null);
    await pumpEventQueue();
    emit(ProcessingStateMessage.ready);
    return LoadResponse(duration: duration);
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
    ConcatenatingInsertAllRequest request,
  ) async {
    playlist.insertAll(request.index, request.children.map(_uri));
    native.inserting.complete();
    await native.holdInsert?.future;
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    ConcatenatingRemoveRangeRequest request,
  ) async {
    playlist.removeRange(request.startIndex, request.endIndex);
    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async => SetShuffleOrderResponse();

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async =>
      DisposeResponse();
}
