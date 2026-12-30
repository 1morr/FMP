import 'dart:async';

import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/relay/stream_relay.dart';

/// 四個平台共用的音訊後端：串流先交給 [StreamRelay] 轉送，真的播放器
/// （[createPlayer]，just_audio 或 media_kit）只播本機的網址。
///
/// 網址過期、斷線由轉送那層處理，播放器不知道；轉送也救不回來時，已經緩衝的
/// 照常播完，要用到拿不到的那段才報失敗。
///
/// 整個沒有網路時（決定 0155），還有聲音就由轉送繼續試；緩衝的也播完了（或本來
/// 就沒在出聲）就叫轉送停手、報 [AudioBackendError.networkAway]，之後的等待由呼叫
/// 端負責，兩邊不會同時重試。播放器沒壞，手上預載的下一首還能換過去播。
///
/// 播放器自己壞了（報錯，或開到一半沒開完就要換別首）就丟掉、下一次載入用
/// 新的：卡住的項目可能凍結同一個 AVPlayer 之後的開檔（事實 I4）。丟掉的在
/// 背景一個一個釋放，不擋新的。[replacePlayers] 是 false 時一直用同一個：
/// 同時銷毀好幾個 libmpv 會讓整個行程崩潰（事實 W5），它開新的檔也不會被
/// 舊的卡住。
class RelayedBackend implements AudioBackend {
  RelayedBackend({
    required this.relay,
    required this.createPlayer,
    this.replacePlayers = true,
  });

  /// 由這個後端擁有：[dispose] 時一起關掉。
  final StreamRelay relay;
  final AudioBackend Function() createPlayer;
  final bool replacePlayers;

  final _states = StreamController<AudioBackendState>.broadcast();
  AudioBackendState _state = const AudioBackendState();

  AudioBackend? _player;

  /// 換新的播放器時要接著用的音量。
  double _gain = 1;
  StreamSubscription<AudioBackendState>? _subscription;

  /// [_player] 報過錯，或還有沒開完的檔。
  bool _suspect = false;

  /// 因為沒有網路放手過：預載的還能換過去，重開別的就用新的播放器。
  bool _stalled = false;

  /// 丟掉的播放器依序釋放。
  Future<void> _disposing = Future.value();

  _Item? _current;
  _Item? _next;

  /// 每次 [load] 加一；做到一半發現不是自己的就表示被取代了。
  int _generation = 0;

  /// 每次 [preload] 或換掉目前這條時加一，同上。
  int _preloads = 0;

  /// 每次 [play]、[pause]、[load] 加一：[play] 要先確定轉送還活著，這期間
  /// 按了暫停就不播了。
  int _playTurn = 0;

  @override
  AudioBackendState get state => _state;

  @override
  Stream<AudioBackendState> get states => _states.stream;

  @override
  Future<void> load(AudioStream stream, {RenewStream? renew}) async {
    final failed = _state.status == AudioBackendStatus.failed;
    // 播放器已經自己接到預載的那條了。
    if (identical(stream, _current?.original) && !failed) return;
    // 要播卻一直沒聲音就被換掉：播放器可能卡住了。
    if (_state.playing &&
        (_state.status == AudioBackendStatus.buffering ||
            _state.status == AudioBackendStatus.loading)) {
      _suspect = true;
    }
    final generation = ++_generation;
    ++_playTurn;
    final previous = _current;
    // 播放器還沒收下的預載不能換過去：它手上沒有這一項，照常重開。
    final next = _next;
    final preloaded =
        !_suspect &&
            next != null &&
            next.accepted &&
            identical(stream, next.original)
        ? next
        : null;
    if (preloaded == null) {
      _suspect |= _stalled;
      _dropNext();
    } else {
      _next = null;
      ++_preloads;
    }
    _current = preloaded;
    _emit(
      AudioBackendState(stream: stream, status: AudioBackendStatus.loading),
    );
    try {
      final _Item item;
      if (preloaded != null) {
        item = preloaded;
      } else {
        // 開好前先安靜，開好後停在開頭；just_audio 的 playing 會跨來源保留。
        await _silence();
        final relayed = await relay.open(stream, renew: renew);
        if (generation != _generation) return relayed.release();
        item = _current = _Item(stream, relayed);
      }
      _stalled = false;
      final stuck = _watchForAway(item);
      final player = _usablePlayer();
      _suspect = true;
      final opening = player.load(item.local);
      final broken = await Future.any([
        opening.then<AudioBackendError?>((_) => null),
        // 放手過的預載：手上有的照樣播，一點都沒有才會開不起來。
        if (item.relayed.error?.networkAway ?? false)
          Future.delayed(_switchPatience, () => item.relayed.error)
        else
          item.relayed.broken,
        stuck,
      ]);
      if (generation != _generation) return;
      if (broken != null) throw broken;
      _suspect = false;
      _onPlayerState(player.state);
      _watchForBreaking(item);
    } on AudioBackendError catch (error) {
      if (generation != _generation) return;
      _fail(error);
      rethrow;
    } on Object {
      // 被丟掉的播放器怎麼收場都不關這一次的事。
      if (generation != _generation) return;
      rethrow;
    } finally {
      previous?.relayed.release();
    }
  }

  static const _switchPatience = Duration(seconds: 1);

  /// 沒有網路時，沒聲音要持續這麼久才算播完手上的：剛換到預載的那條、拖動時，
  /// 播放器會先報一下緩衝中，手上其實還有。
  static const _dryPatience = Duration(milliseconds: 500);
  Timer? _dryTimer;

  @override
  Future<void> preload(AudioStream? stream, {RenewStream? renew}) async {
    if (stream != null && identical(stream, _next?.original)) return;
    final onTopOf = _current;
    final hadNext = _next != null;
    _dropNext();
    final player = _player;
    if (onTopOf == null || player == null || _ended) return;
    final turn = _preloads;
    // 先撤掉舊的：要新的這段時間目前這條播完，也不會接到它。
    if (hadNext) await player.preload(null);
    if (stream == null || turn != _preloads) return;
    final RelayedStream relayed;
    try {
      relayed = await relay.open(stream, renew: renew);
    } on AudioBackendError {
      // 預載壞了不報（介面的約定）；輪到它時重開，那時才報。
      return;
    }
    // 開的這段時間播完了也不給：它會自己接著播。
    if (turn != _preloads || !identical(onTopOf, _current) || _ended) {
      return relayed.release();
    }
    final item = _next = _Item(stream, relayed);
    unawaited(
      relayed.broken.then((error) async {
        // 還沒輪到就壞了：撤掉，免得播放器自己接到它。沒有網路不算壞。
        if (!identical(_next, item) || error.networkAway) return;
        _dropNext();
        await player.preload(null);
      }),
    );
    await player.preload(item.local);
    item.accepted = true;
  }

  bool get _ended => _state.status == AudioBackendStatus.completed;

  void _dropNext() {
    ++_preloads;
    _next?.relayed.release();
    _next = null;
  }

  AudioBackend _usablePlayer() {
    if (_player case final player? when !_suspect || !replacePlayers) {
      return player;
    }
    if (_player case final old?) {
      unawaited(_subscription?.cancel());
      _disposing = _disposing
          .then((_) => old.dispose())
          // 卡住的不等它。
          .timeout(const Duration(seconds: 10))
          .catchError((Object _) {});
    }
    // 播放器照呼叫的順序做事：排在載入前面，出聲時已經是這個音量。
    final player = _player = createPlayer()..setVolume(_gain).ignore();
    _subscription = player.states.listen(_onPlayerState);
    return player;
  }

  void _onPlayerState(AudioBackendState player) {
    if (_state.status == AudioBackendStatus.failed) return;
    if (identical(player.stream, _next?.local) && _next != null) {
      // 播放器自己接到預載的那條。
      final previous = _current;
      final item = _current = _next!;
      _next = null;
      ++_preloads;
      previous?.relayed.release();
      _watchForBreaking(item);
    }
    final item = _current;
    if (item == null || !identical(player.stream, item.local)) return;
    if (player.status == AudioBackendStatus.failed) {
      return _fail(
        player.error ?? const AudioBackendError(ParseFailure(), 'failed'),
      );
    }
    final length = item.relayed.duration;
    if (player.status == AudioBackendStatus.completed &&
        length != null &&
        length - _state.position > const Duration(seconds: 3)) {
      // 離索引寫的長度還很遠：播放器把沒拿到的當成沒有（事實 M14）。
      return _fail(
        AudioBackendError(
          const NetworkError(),
          'ended at ${_state.position} of $length',
        ),
      );
    }
    _emit(
      AudioBackendState(
        stream: item.original,
        status: player.status,
        playing: player.playing,
        position: player.position,
        duration: length ?? player.duration,
      ),
    );
    _failWhenDry();
  }

  void _watchForBreaking(_Item item) {
    unawaited(
      item.relayed.broken.then((_) {
        if (identical(item, _current)) _failWhenDry();
      }),
    );
    _watchForAway(item);
  }

  /// [item] 沒有網路時：正在出聲就讓轉送繼續試，其他時候（開啟中、緩衝的播完
  /// 了、暫停中）叫它停手。開啟中的停手時，回傳的 Future 帶著錯誤完成。
  Future<AudioBackendError> _watchForAway(_Item item) {
    final stuck = Completer<AudioBackendError>();
    void onAway() {
      if (!identical(item, _current)) return;
      if (_state.status == AudioBackendStatus.loading) {
        item.relayed.giveUp();
        if (!stuck.isCompleted) stuck.complete(item.relayed.error);
      } else if (!_state.playing) {
        _letGo();
      } else {
        _failWhenDry();
      }
    }

    item.relayed.onAway = onAway;
    return stuck.future;
  }

  /// 轉送不再重試，連還沒輪到的預載也是。
  void _letGo() {
    _current?.relayed.giveUp();
    _next?.relayed.giveUp();
  }

  /// 目前這條拿不到後面的資料、緩衝的也播完了：不會再出聲，報失敗。還有
  /// 緩衝時照常播，暫停中的等繼續播時再說。
  void _failWhenDry({bool patient = true}) {
    final relayed = _current?.relayed;
    final error =
        relayed?.error ??
        ((relayed?.isAway ?? false)
            ? const AudioBackendError.networkAway()
            : null);
    if (error == null || !_state.playing) return;
    if (_state.status
        case AudioBackendStatus.buffering || AudioBackendStatus.loading) {
      if (!error.networkAway || !patient) return _fail(error);
      final item = _current;
      _dryTimer ??= Timer(_dryPatience, () {
        _dryTimer = null;
        _failWhenDry(patient: !identical(item, _current));
      });
    } else {
      _dryTimer?.cancel();
      _dryTimer = null;
    }
  }

  void _fail(AudioBackendError error) {
    if (_state.status == AudioBackendStatus.failed) return;
    if (error.networkAway) {
      _stalled = true;
      _letGo();
    } else {
      _suspect = true;
    }
    _emit(
      _state.copyWith(
        status: AudioBackendStatus.failed,
        playing: false,
        error: () => error,
      ),
    );
    unawaited(_silence());
  }

  /// 讓播放器別出聲；它可能已經壞了，出錯不管。
  Future<void> _silence() async {
    final player = _player;
    if (player == null || !player.state.playing) return;
    try {
      await player.pause().timeout(const Duration(seconds: 1));
    } on Object {
      // 下一次載入會換掉它。
    }
  }

  @override
  Future<void> play() async {
    final turn = ++_playTurn;
    // 暫停很久、App 在背景被凍結過，轉送可能已經不在聽了（iOS）。
    final sameAddress = await relay.listen();
    if (turn != _playTurn) return;
    if (!sameAddress) return _failMoved();
    await _player?.play();
  }

  /// 給播放器的網址都不能用了：要重開。
  void _failMoved() =>
      _fail(const AudioBackendError(NetworkError(), 'the local relay moved'));

  @override
  Future<void> pause() async {
    ++_playTurn;
    await _player?.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    final generation = _generation;
    final sameAddress = await relay.listen();
    if (generation != _generation) return;
    if (!sameAddress) return _failMoved();
    // AVPlayer 跳到剛好結尾會一直等資料、不算播完；差一點的地方馬上播完。
    if (_current?.relayed.duration case final length?) {
      final last = length - const Duration(milliseconds: 250);
      if (position > last && last > Duration.zero) position = last;
    }
    await _player?.seek(position);
  }

  @override
  Future<void> setVolume(double gain) async {
    _gain = gain;
    await _player?.setVolume(gain);
  }

  @override
  Future<void> dispose() async {
    ++_generation;
    ++_playTurn;
    _dryTimer?.cancel();
    _dropNext();
    await _subscription?.cancel();
    await _disposing;
    await _player?.dispose();
    await relay.close();
    await _states.close();
  }

  void _emit(AudioBackendState next) {
    if (next == _state) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }
}

/// 一條串流，與它在本機的那一條。
class _Item {
  _Item(this.original, this.relayed)
    : local = AudioStream(
        url: relayed.url,
        codec: original.codec,
        bitrate: original.bitrate,
      );

  /// 呼叫端給的；[AudioBackendState.stream] 報的是它。
  final AudioStream original;
  final RelayedStream relayed;

  /// 給播放器的。
  final AudioStream local;

  /// 當預載交給播放器、它已經收下。
  bool accepted = false;
}
