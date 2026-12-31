import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/backend_items.dart';
import 'package:fmp/playback/backends/backend_states.dart';
import 'package:media_kit/media_kit.dart' as mk;

/// Windows 的播放器（brief〈播放〉、事實 K1）：media_kit（libmpv）。播的是
/// `RelayedBackend` 給的本機網址；header、斷線與過期都由那層處理，這裡不用
/// `renew`。
///
/// media_kit 的 `open()` 開不了也不會丟錯，錯誤只出現在 mpv 的 log
/// （事實 W4），所以 [load] 等到長度出現、出錯或逾時才回來。長度直接問 mpv
/// （[_lengthOf]）：mpv 只在屬性的值變了才通知，下一首剛好一樣長就等不到。
///
/// 建好時設 [mpvOptions]（事實 K4）；設完呼叫 [onMpvOptions]（失敗時帶著
/// 錯誤，照預設設定繼續播）。介面規定後端不寫 log，由組裝的平台層記。
///
/// 預載的那條是 mpv playlist 的第二項（`loadfile append`）：mpv 在目前這條
/// 整個讀完後先開它（`prefetch-playlist`，事實 K33），目前這條播完就自己
/// 接過去（media_kit 的 `keep-open=yes` 只在最後一項停）；[load] 它時跳
/// 過去、不重開。換過去之後把播過的那項移掉，清單最多兩項。後面還有項目時，
/// mpv 報的播完只是正要接過去，播完由 [_onIndex] 報。
class MediaKitBackend implements AudioBackend {
  MediaKitBackend({
    this.loadTimeout = const Duration(seconds: 20),
    this.onMpvOptions,
    @visibleForTesting mk.PlatformPlayer? native,
  }) {
    if (native == null) mk.MediaKit.ensureInitialized();
    _player = mk.Player(platformPlayer: native);
    _options = _setMpvOptions();
    final stream = _player.stream;
    _subscriptions = [
      // 事實 K4：先看 buffering 再看 playing。
      stream.buffering.listen((_) => _states.update(_withStatus)),
      stream.playing.listen((playing) {
        if (_movingOn || _goingOn) return;
        _states.update((s) => _withStatus(s.copyWith(playing: playing)));
      }),
      stream.completed.listen((_) => _states.update(_withStatus)),
      stream.position.listen((p) {
        // 開好之前報的可能還是上一條的位置。
        if (_opened) _states.position(p);
      }),
      stream.duration.listen((d) {
        if (_loaded == null) {
          _states.update((s) => s.copyWith(duration: () => d));
        }
      }),
      stream.playlist.listen((playlist) => _onIndex(playlist.index)),
      stream.log.listen((log) {
        final category = classifyMpvLog(log.prefix, log.level, log.text);
        if (category == null) return;
        final error = AudioBackendError(category, '${log.prefix}: ${log.text}');
        if (_loaded case final loaded? when !loaded.isCompleted) {
          loaded.completeError(error);
        } else {
          _states.fail(error);
        }
      }),
    ];
  }

  /// 開啟串流最多等多久；逾時就當成一直在緩衝（交給呼叫端的看門狗）。
  final Duration loadTimeout;

  final void Function(Object? error)? onMpvOptions;

  /// 只播音訊時的 mpv 設定（事實 K4）：`vid=no` 不解碼影片軌（B 站的串流
  /// 只有音訊，YouTube 退到 muxed 時省 200–400 MB），`prefetch-playlist=yes`
  /// 讓 mpv playlist 的下一項先開（預載下一首用）。
  static const mpvOptions = {'vid': 'no', 'prefetch-playlist': 'yes'};

  late final Future<void> _options;

  late final mk.Player _player;
  final _states = BackendStates();
  late final List<StreamSubscription<Object?>> _subscriptions;

  /// 載入中時，長度出現就以 true 完成、被下一次載入取代就以 false 完成、
  /// mpv 報錯就失敗。
  Completer<bool>? _loaded;

  /// 每次 [load] 加一；載入完時不是自己的就表示被取代了。
  int _generation = 0;

  /// 載入完成之後才把 mpv 的狀態當真；之前 mpv 報的是上一條或還沒開好。
  bool _opened = false;

  /// 最後一次是按播放（不是暫停）；播完時 mpv 自己的暫停不算。
  bool _wantsToPlay = false;

  /// 播完後拖回去、正要接著播（[seek]）：這期間 mpv 還報著它自己的暫停。
  bool _goingOn = false;

  bool _disposed = false;

  final _items = BackendItems();

  /// 改清單（預載、換到預載的那項）一次一個，照呼叫的順序。
  final _edits = SerialEdits();

  @override
  AudioBackendState get state => _states.current;

  @override
  Stream<AudioBackendState> get states => _states.stream;

  Future<void> _setMpvOptions() async {
    try {
      for (final MapEntry(:key, :value) in mpvOptions.entries) {
        await _native.setProperty(key, value);
      }
      onMpvOptions?.call(null);
    } catch (error) {
      onMpvOptions?.call(error);
    }
  }

  /// mpv 播完目前這條、正要自己接到預載的那條：這幾毫秒它報播完、不在播，
  /// 接著位置才變。這時照著報，呼叫端會以為要自己換下一首；media_kit 的
  /// `play()` 還會跳回清單開頭重播這條。
  bool get _movingOn => _player.state.completed && _items.preloaded != null;

  AudioBackendState _withStatus(AudioBackendState s) {
    if (!_opened || _movingOn || _goingOn) return s;
    final mpv = _player.state;
    return s.copyWith(
      status: mpv.completed
          ? AudioBackendStatus.completed
          : mpv.buffering
          ? AudioBackendStatus.buffering
          : AudioBackendStatus.ready,
    );
  }

  @override
  Future<void> load(AudioStream stream, {RenewStream? renew}) async {
    final generation = ++_generation;
    await _options;
    if (generation != _generation) return;
    var plan = _items.planLoad(stream);
    if (plan is AlreadyCurrent) return;
    // 播完停在最後才加的下一條：mpv 會自己接過去，這裡是搶在它接之前；
    // media_kit 還記著播完，重開才乾淨。
    if (plan is SwitchTo && _player.state.completed) plan = const Reopen();
    if (_loaded case final previous? when !previous.isCompleted) {
      previous.complete(false);
    }
    _opened = false;
    _states.reset(stream);
    final loaded = _loaded = Completer<bool>();
    // 先接上等待，mpv 在 open 期間就報錯時才不會成為沒人處理的錯誤。
    final waiting = loaded.future.timeout(loadTimeout, onTimeout: () => true)
      ..ignore();
    try {
      if (plan case SwitchTo(:final index)) {
        await _edits.run(() async {
          if (generation != _generation) return;
          _items.moveTo(index);
          // 不用 media_kit 的 jump：它會先 play()，暫停中的這條會漏出一點
          // 聲音（事實 K33）。原本在播就接著播，暫停就還是暫停。
          await _native.setProperty('playlist-pos', '$index');
        });
        unawaited(_completeWhenOpen(loaded, stream, index: index));
      } else {
        _items.clear();
        _wantsToPlay = false;
        await _player.open(mk.Media(stream.url.toString()), play: false);
        unawaited(_completeWhenOpen(loaded, stream, index: 0));
      }
      if (!await waiting || generation != _generation) return;
      // 位置變了才移：先移的話 mpv 報的位置前後都是 0，等於沒通知。
      if (plan is SwitchTo) unawaited(_edits.run(_dropPlayed));
    } on AudioBackendError catch (error) {
      if (generation != _generation) return;
      _states.fail(error);
      rethrow;
    } finally {
      if (identical(_loaded, loaded)) _loaded = null;
    }
    if (plan is Reopen) _items.opened(stream);
    final duration = await _lengthOf(stream) ?? Duration.zero;
    if (generation != _generation) return;
    _opened = true;
    _states.update((s) {
      // 從開頭播；media_kit 這時記的可能還是上一條的位置。
      final next = _withStatus(
        s.copyWith(playing: _player.state.playing, duration: () => duration),
      );
      // 逾時時長度還是 0：當成一直在緩衝（事實 W4），交給呼叫端記錄。
      return duration == Duration.zero
          ? next.copyWith(status: AudioBackendStatus.buffering)
          : next;
    });
  }

  mk.NativePlayer get _native => _player.platform! as mk.NativePlayer;

  static const _askAgain = Duration(milliseconds: 10);

  /// mpv 開好的是 [stream] 時它的長度；還沒開好、放的是別條或不知道時是 null。
  Future<Duration?> _lengthOf(AudioStream stream) async {
    if (await _native.getProperty('path') != stream.url.toString()) return null;
    final seconds = double.tryParse(await _native.getProperty('duration'));
    return seconds == null || seconds <= 0
        ? null
        : Duration(microseconds: (seconds * 1e6).round());
  }

  /// [stream] 開好、清單也換到 [index] 時完成 [loaded]。清單的位置在
  /// media_kit 處理完「開始放這個檔」之後才變，之前它記的播完是上一條的。
  Future<void> _completeWhenOpen(
    Completer<bool> loaded,
    AudioStream stream, {
    required int index,
  }) async {
    while (identical(_loaded, loaded) && !loaded.isCompleted) {
      if (_player.state.playlist.index == index &&
          await _lengthOf(stream) != null) {
        if (!loaded.isCompleted) loaded.complete(true);
        return;
      }
      await Future<void>.delayed(_askAgain);
    }
  }

  /// 自己接過去的 [stream] 開好後補上長度。
  Future<void> _reportLength(AudioStream stream) async {
    final since = Stopwatch()..start();
    while (_loaded == null &&
        !_disposed &&
        identical(_items.current, stream) &&
        since.elapsed < loadTimeout) {
      if (await _lengthOf(stream) case final length?) {
        if (_disposed || !identical(_states.current.stream, stream)) return;
        return _states.update((s) => s.copyWith(duration: () => length));
      }
      await Future<void>.delayed(_askAgain);
    }
  }

  @override
  Future<void> preload(AudioStream? stream, {RenewStream? renew}) =>
      _edits.run(() async {
        final onTopOf = _items.current;
        if (onTopOf == null) return;
        final edit = _items.preload(stream);
        if (edit == null) return;
        for (final index in edit.remove) {
          await _player.remove(index);
        }
        final next = edit.append;
        if (next == null) return;
        await _player.add(mk.Media(next.url.toString()));
        if (!_items.appended(next, onTopOf: onTopOf)) {
          // 加的期間清單被新的載入換掉了：open 已經換掉整個清單，加的那項若
          // 接在後面就移掉。
          final medias = _player.state.playlist.medias;
          if (medias.length > 1 && medias.last.uri == next.url.toString()) {
            await _player.remove(medias.length - 1);
          }
        }
      });

  /// mpv 的位置變了：是自己接到預載的那項，就報播完並從它的開頭報起，再
  /// 移掉播過的。載入中（[_loaded]）的位置變化歸 [load]。
  void _onIndex(int index) {
    if (_loaded != null) return;
    final next = _items.moveTo(index);
    if (next == null) return;
    _states.advancedTo(next);
    unawaited(_edits.run(_dropPlayed));
    unawaited(_reportLength(next));
  }

  Future<void> _dropPlayed() async {
    for (final index in _items.dropPlayed()) {
      await _player.remove(index);
    }
  }

  @override
  Future<void> play() {
    _wantsToPlay = true;
    return _player.play();
  }

  @override
  Future<void> pause() {
    _wantsToPlay = false;
    return _player.pause();
  }

  /// 跳到最尾時停在結尾前這麼多，讓它自己播完（和 `RelayedBackend` 一樣）。
  static const _beforeEnd = Duration(milliseconds: 250);

  /// 播完時 mpv 自己暫停（`keep-open-pause` 預設 yes，mpv 0.36 options.rst），
  /// 拖回去也不放開；沒有人按過暫停就接著播。
  ///
  /// 不跳到剛好結尾：已經在結尾、或暫停中跳過去時，mpv 不再通知播完，之後
  /// 會停在「在播」卻沒有聲音（ISSUES 84）。比 [_beforeEnd] 短的從頭播。不能
  /// 先等別的再跳：途中按播放，media_kit 還記著播完，會從頭重播。
  @override
  Future<void> seek(Duration position) async {
    final length = _states.current.duration ?? Duration.zero;
    if (length > Duration.zero && position > length - _beforeEnd) {
      position = length > _beforeEnd ? length - _beforeEnd : Duration.zero;
    }
    if (!_wantsToPlay || !_player.state.completed) {
      await _player.seek(position);
      return _states.seekedTo(position);
    }
    final generation = _generation;
    _goingOn = true;
    try {
      await _player.seek(position);
      // 這期間按了暫停或換了一首，就不播。
      if (_wantsToPlay && generation == _generation) {
        // 先報離開了播完：剩下的可能在 play 回來前就播完，呼叫端會把新的
        // 播完當成上一次的，一直等下去。
        _states.update(
          (s) => s.copyWith(
            status: AudioBackendStatus.ready,
            playing: true,
            position: position,
          ),
        );
        await _player.play();
      }
    } finally {
      _goingOn = false;
    }
    if (generation != _generation) return;
    _states.update(
      (s) => _withStatus(s.copyWith(playing: _player.state.playing)),
    );
    _states.seekedTo(position);
  }

  @override
  Future<void> setVolume(double gain) => _player.setVolume(mpvVolume(gain));

  @override
  Future<void> dispose() async {
    _disposed = true;
    if (_loaded case final loaded? when !loaded.isCompleted) {
      loaded.complete(false);
    }
    for (final s in _subscriptions) {
      await s.cancel();
    }
    // 事實 W5：同時 dispose 多個 player 會原生崩潰；App 只有這一個，壞了也
    // 重用（`RelayedBackend.replacePlayers`）。
    await _player.dispose();
    await _states.close();
  }
}

/// 波形的倍數換成 mpv 的 `volume`（0–100）：mpv 把它除以 100 再三次方才乘上去。
double mpvVolume(double gain) => 100 * math.pow(gain, 1 / 3).toDouble();

/// mpv 的一筆 log 是不是播放失敗，是的話轉成錯誤分類；不是就回 null。
///
/// 照 media_kit 1.2.6 轉發到 `stream.error` 的那幾種（`real.dart`），再加上
/// 它不轉發的 `ao`（音訊輸出裝置失敗，事實 W4）：
/// - `ffmpeg` 的 `tcp:`、`stream`、`file`：開不了網址，算網路。
/// - `ao`、`ad`、`vd`：輸出或解碼失敗，算不支援。
/// - `cplayer`：只有讓這首播不下去的才算（事實 W13）：認不得格式、開不了
///   音訊裝置、沒有可播的軌是不支援，其他 `fatal` 是解析失敗；其餘 error
///   （例如「不能 seek」）聲音照常，不算。
AppError? classifyMpvLog(String prefix, String level, String text) {
  if (level != 'error' && level != 'fatal') return null;
  return switch (prefix) {
    'ffmpeg' when text.startsWith('tcp:') => const NetworkError(),
    'stream' || 'file' => const NetworkError(),
    'ao' || 'ad' || 'vd' => const Unsupported(),
    'cplayer' when _fatalPlayerErrors.any(text.startsWith) =>
      const Unsupported(),
    'cplayer' when level == 'fatal' => const ParseFailure(),
    _ => null,
  };
}

/// mpv 0.36 的 `cplayer` 在 error 級寫、但這首就播不下去的訊息開頭（事實
/// W13；`No video or audio streams selected` 是 fatal 級）。
const _fatalPlayerErrors = [
  'Failed to recognize file format',
  'Could not open/initialize audio device',
  'No video or audio streams selected',
];
