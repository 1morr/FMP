import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/media_kit_backend.dart';
import 'package:media_kit/media_kit.dart' as mk;

/// Windows 的播放器播完之後（ISSUES 84）：拖回去接著播，沒有人要它播時不
/// 出聲。[_Mpv] 照 media_kit 1.2.6 與 mpv 0.36 播完時的樣子報。
void main() {
  const five = Duration(seconds: 5);
  final song = AudioStream(url: Uri.parse('http://127.0.0.1/a'));
  final another = AudioStream(url: Uri.parse('http://127.0.0.1/b'));
  late _Mpv mpv;
  late MediaKitBackend backend;
  late List<AudioBackendState> seen;

  setUp(() async {
    mpv = _Mpv();
    backend = MediaKitBackend(native: mpv);
    seen = [];
    await backend.load(song);
    await backend.play();
    await pumpEventQueue();
    backend.states.listen(seen.add);
  });
  tearDown(() => backend.dispose());

  Future<void> playToTheEnd() async {
    mpv.reachTheEnd();
    await pumpEventQueue();
    expect(backend.state.status, AudioBackendStatus.completed);
    seen.clear();
  }

  test('dragging back after the end goes on playing from there', () async {
    await playToTheEnd();
    await backend.seek(five);
    await pumpEventQueue();

    expect(mpv.paused, isFalse);
    expect(backend.state.playing, isTrue);
    expect(backend.state.status, AudioBackendStatus.ready);
    expect(backend.state.position, five);
    // 中途報一次「停了」，呼叫端會當成系統暫停。
    expect(
      seen.where((s) => s.status == AudioBackendStatus.ready && !s.playing),
      isEmpty,
    );
  });

  test('dragging back stays quiet when paused after the end', () async {
    await playToTheEnd();
    await backend.pause();
    await backend.seek(five);
    await pumpEventQueue();

    expect(mpv.paused, isTrue);
    expect(backend.state.playing, isFalse);
  });

  test('a pause while dragging back wins', () async {
    await playToTheEnd();
    mpv.holdSeeks = Completer();
    final seeking = backend.seek(five);
    await pumpEventQueue();
    await backend.pause();
    mpv.holdSeeks!.complete();
    await seeking;
    await pumpEventQueue();

    expect(mpv.paused, isTrue);
    expect(backend.state.playing, isFalse);
  });

  test('dragging a paused song stays paused', () async {
    await backend.pause();
    await backend.seek(five);
    await pumpEventQueue();

    expect(mpv.paused, isTrue);
    expect(backend.state.playing, isFalse);
  });

  test('a new song does not inherit the wish to play', () async {
    await playToTheEnd();
    await backend.load(another);
    mpv.reachTheEnd();
    await pumpEventQueue();
    await backend.seek(five);
    await pumpEventQueue();

    expect(mpv.paused, isTrue);
    expect(backend.state.playing, isFalse);
  });
}

/// 只有後端用到的那幾個方法；其他的一叫就失敗。
class _Mpv implements mk.NativePlayer {
  final _events = _Events();

  @override
  mk.PlayerState state = const mk.PlayerState();

  @override
  mk.PlayerStream get stream => _events.stream;

  @override
  set stream(mk.PlayerStream value) => throw UnsupportedError('stream');

  bool paused = true;
  String _path = '';

  /// 給了就讓 [seek] 停在這裡，直到它完成。
  Completer<void>? holdSeeks;

  void _set({bool? playing, bool? completed}) {
    state = state.copyWith(playing: playing, completed: completed);
    if (playing != null) _events.playingController.add(playing);
    if (completed != null) _events.completedController.add(completed);
  }

  /// `keep-open=yes`：播完自己按暫停。
  void reachTheEnd() {
    paused = true;
    _set(playing: false, completed: true);
  }

  @override
  Future<void> open(
    mk.Playable playable, {
    bool play = true,
    bool synchronized = true,
  }) async {
    _path = (playable as mk.Media).uri;
    paused = !play;
    state = state.copyWith(playlist: mk.Playlist([playable]));
    _set(playing: play, completed: false);
  }

  @override
  Future<void> play({bool synchronized = true}) async {
    paused = false;
    _set(playing: true);
  }

  @override
  Future<void> pause({bool synchronized = true}) async {
    paused = true;
    _set(playing: false);
  }

  @override
  Future<void> seek(Duration duration, {bool synchronized = true}) async {
    await holdSeeks?.future;
    _set(completed: false);
  }

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {}

  @override
  Future<String> getProperty(
    String property, {
    bool waitForInitialization = true,
  }) async => property == 'path' ? _path : '10';

  @override
  Future<void> dispose({bool synchronized = true}) => _events.dispose();

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Events extends mk.PlatformPlayer {
  _Events() : super(configuration: const mk.PlayerConfiguration());
}
