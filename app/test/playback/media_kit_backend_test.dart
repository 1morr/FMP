import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/media_kit_backend.dart';
import 'package:media_kit/media_kit.dart' as mk;

/// Windows 的播放器播完之後（ISSUES 84）：拖回去接著播，沒有人要它播時不
/// 出聲；跳到最尾也要算播完。[_Mpv] 照 media_kit 1.2.6 與 mpv 0.36 的樣子報。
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
    // 一開始就從拖到的地方報，不能說「在播」卻還是結尾的位置。
    expect(seen.map((s) => s.position), everyElement(five));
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

  group('to the very end', () {
    const ten = Duration(seconds: 10);

    /// 播得到結尾、報了播完；拖回去也還會出聲。
    Future<void> endsAndComesBack() async {
      await pumpEventQueue();
      mpv.playOn();
      await pumpEventQueue();
      expect(backend.state.status, AudioBackendStatus.completed);
      await backend.seek(Duration.zero);
      await pumpEventQueue();
      expect(mpv.sounding, isTrue);
      expect(backend.state.status, AudioBackendStatus.ready);
      expect(backend.state.playing, isTrue);
    }

    test('again after the end is the end again', () async {
      await playToTheEnd();
      for (var i = 0; i < 3; i++) {
        await backend.seek(ten);
        await pumpEventQueue();
        mpv.playOn();
        await pumpEventQueue();
        expect(backend.state.status, AudioBackendStatus.completed);
      }
      await endsAndComesBack();
    });

    test('says it left the end before it ends again, however soon', () async {
      await playToTheEnd();
      mpv.endsAtOnce = true;
      await backend.seek(ten);
      await pumpEventQueue();
      // 沒離開過，呼叫端會當成上一次的播完，一直等下去。
      expect(seen.first.status, AudioBackendStatus.ready);
      expect(seen.first.playing, isTrue);
      expect(seen.last.status, AudioBackendStatus.completed);
    });

    test('while paused, then play', () async {
      await backend.pause();
      await backend.seek(ten);
      await pumpEventQueue();
      expect(backend.state.playing, isFalse);
      await backend.play();
      await endsAndComesBack();
    });

    test('of a song shorter than the margin', () async {
      mpv.length = const Duration(milliseconds: 200);
      await backend.load(another);
      await backend.play();
      await playToTheEnd();
      await backend.seek(mpv.length);
      await endsAndComesBack();
    });

    test('whose length changed after it was opened', () async {
      mpv.correctLength(const Duration(seconds: 8));
      await playToTheEnd();
      await backend.seek(const Duration(seconds: 8));
      await endsAndComesBack();
    });

    test('is left alone when the length is not known', () async {
      mpv.correctLength(Duration.zero);
      await pumpEventQueue();
      await backend.seek(five);
      expect(mpv.position, five);
    });
  });

  test('pausing and playing while dragging back goes on from there', () async {
    await playToTheEnd();
    final seeking = backend.seek(five);
    await backend.pause();
    await backend.play();
    await seeking;
    await pumpEventQueue();

    expect(mpv.sounding, isTrue);
    expect(mpv.position, five);
    expect(backend.state.playing, isTrue);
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

  /// 剩下的太短：[play] 還沒回來就播完了。
  bool endsAtOnce = false;

  Duration length = const Duration(seconds: 10);
  Duration position = Duration.zero;

  void correctLength(Duration value) {
    length = value;
    _events.durationController.add(value);
  }

  /// mpv 的 `eof-reached`。
  bool _ended = false;

  bool get sounding => !paused && !_ended;

  /// 沒暫停的話播到結尾。
  void playOn() {
    if (sounding) reachTheEnd();
  }

  /// `keep-open=yes`：播完自己按暫停。
  void reachTheEnd() {
    paused = true;
    _ended = true;
    position = length;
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
    _ended = false;
    position = Duration.zero;
    state = state.copyWith(playlist: mk.Playlist([playable]));
    _set(playing: play, completed: false);
  }

  @override
  Future<void> play({bool synchronized = true}) async {
    _set(playing: true);
    if (state.completed) await seek(Duration.zero);
    paused = false;
    if (endsAtOnce) reachTheEnd();
  }

  @override
  Future<void> pause({bool synchronized = true}) async {
    paused = true;
    _set(playing: false);
  }

  /// 已經在結尾時再跳到剛好結尾：`eof-reached` 一直是 yes，沒有變就不通知，
  /// 而 media_kit 已經把播完清掉。暫停中跳過去也不通知（真的 libmpv 量到的，
  /// `docs/evidence/issue-83-84/`）。
  @override
  Future<void> seek(Duration duration, {bool synchronized = true}) async {
    await holdSeeks?.future;
    final silent = _ended || paused;
    position = duration;
    _ended = length > Duration.zero && duration >= length;
    _set(completed: false);
    if (_ended && !silent) reachTheEnd();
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
  }) async {
    if (property == 'path') return _path;
    return length == Duration.zero ? '' : '${length.inMicroseconds / 1e6}';
  }

  @override
  Future<void> dispose({bool synchronized = true}) => _events.dispose();

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Events extends mk.PlatformPlayer {
  _Events() : super(configuration: const mk.PlayerConfiguration());
}
