import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/playback/stream_resolver.dart';
import 'package:fmp/playback/volume.dart';
import 'package:fmp/plugins/plugins.dart';

/// App 的音訊後端。`main` 用 `platform/audio_backend.dart` 依平台建好再
/// override 進來；測試換成假的。
final audioBackendProvider = Provider<AudioBackend>(
  (ref) => throw StateError('audioBackendProvider is overridden in main()'),
);

/// 看門狗的兩個門檻（事實 W4：長度為零的串流不報錯、一直 buffering）。
/// 超過就當成播放器卡住，和後端報錯走同一條路（重開一次，再不行就失敗）。
/// CDN 不給資料由音訊後端自己先認出來，門檻要比它的長。
class StallTimeouts {
  const StallTimeouts({required this.starting, required this.playing});

  /// 開始載入到出聲：後端開始載入起，還沒出過聲、一直沒有聲音多久算卡住。
  final Duration starting;

  /// 播放中途：出過聲之後，要播卻一直緩衝多久算卡住。
  final Duration playing;
}

/// 看門狗的門檻：比轉送放棄一條串流的時間（約 20 秒）長一點。
final stallTimeoutsProvider = Provider<StallTimeouts>(
  (ref) => const StallTimeouts(
    starting: Duration(seconds: 25),
    playing: Duration(seconds: 25),
  ),
);

/// 沒有網路時怎麼等（[PlaybackStatus.waitingForNetwork]）；測試縮短它。
class NetworkWait {
  const NetworkWait({
    this.every = const Duration(seconds: 2),
    this.giveUpAfter = const Duration(minutes: 10),
    this.retryAtMostEvery = const Duration(seconds: 30),
    this.slowResolve = const Duration(seconds: 3),
  });

  /// 隔多久看一次網路回來沒有。
  final Duration every;

  /// 等這麼久就變成暫停，之後不會自己響起來。
  final Duration giveUpAfter;

  /// 網路時好時壞時，回來一次就重開一次；同一次等待裡最多這麼密，免得一直向
  /// 音源要。
  final Duration retryAtMostEvery;

  /// 解析這麼久還沒好就看一下是不是沒有網路，不等連線逾時。
  final Duration slowResolve;
}

final networkWaitProvider = Provider<NetworkWait>((ref) => const NetworkWait());

/// 系統在 App 沒有聲音時會凍結背景中的 App（iOS，決定 0155）：等網路的期間向它多
/// 要一點時間。用完時它叫 [begin] 給的 `onExpired`，App 隨即可能被凍結。不需要
/// 的平台沒有（[backgroundTimeProvider] 是 null）。
abstract interface class BackgroundTime {
  void begin(void Function() onExpired);
  void end();
}

final backgroundTimeProvider = Provider<BackgroundTime?>((ref) => null);

/// 現在幾點；解析過的串流還能不能用看它。測試換成假的時鐘。
final playbackClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// 正在播的曲目與它的播放狀態；還沒播過是 null。
final playbackProvider = NotifierProvider<Playback, PlaybackState?>(
  Playback.new,
);

enum PlaybackStatus {
  /// 插件正在解析串流。
  resolving,

  /// 音訊後端正在開啟串流。
  loading,

  /// 出過聲、還要播，但在等資料。
  buffering,

  /// 整個沒有網路（決定 0155）：停在這首的這個位置等，回來自己接著播。
  ///
  /// 重試只有一層在做：還有聲音時歸本機轉送（`RelayedBackend`），手上的播完、
  /// 沒聲音了才進這個狀態，之後只有 [Playback] 在試；進來時轉送已經停手。
  waitingForNetwork,
  playing,
  paused,

  /// 播到結尾。
  completed,

  /// 解析或播放失敗，原因在 [PlaybackState.error]。
  failed;

  /// 要播或正在播：播放鈕顯示暫停。
  bool get wantsToPlay => switch (this) {
    resolving ||
    loading ||
    buffering ||
    waitingForNetwork ||
    PlaybackStatus.playing => true,
    paused || completed || failed => false,
  };
}

/// 位置不是照著播放往前走：往回跳或一次跳超過 2 秒，當成拖了進度（seek）。
bool positionJumped(Duration from, Duration to) {
  final moved = to - from;
  return moved.isNegative || moved > const Duration(seconds: 2);
}

class PlaybackState {
  const PlaybackState({
    required this.track,
    required this.status,
    this.stream,
    this.position = Duration.zero,
    this.duration,
    this.error,
  });

  final Track track;
  final PlaybackStatus status;

  /// 解析到的串流；解析完之前是 null。
  final AudioStream? stream;

  final Duration position;

  /// 音訊後端為這一首回報的長度；這一首載入完成之前、或還不知道時是 null。
  /// 畫面用 [effectiveDuration]。
  final Duration? duration;

  /// [status] 是 [PlaybackStatus.failed] 時的錯誤分類；錯誤分類以外的例外
  /// （程式錯誤）是 null，細節在 log。
  final AppError? error;

  /// 畫面顯示的長度：後端回報的長度可信就用它（比插件給的整數秒準），否則用
  /// 曲目自己的時長。可信是大於 0、而且和曲目的時長差在 3 秒或 1%（取大的）
  /// 內；曲目沒有時長時，大於 0 就用。AVPlayer 遇到 CDN 中途斷線會把長度截短
  /// （事實 M14），還不知道時報 0（事實 I4）。
  Duration? get effectiveDuration {
    final reported = duration;
    final own = track.duration;
    if (reported == null || reported <= Duration.zero) return own;
    if (own == null) return reported;
    return (reported - own).abs() <= _durationTolerance(own) ? reported : own;
  }

  /// 後端的長度和曲目時長最多差多少還算同一個：3 秒或 1%，取大的。
  static Duration _durationTolerance(Duration own) {
    final percent = own ~/ 100;
    const floor = Duration(seconds: 3);
    return percent > floor ? percent : floor;
  }

  /// 要播或正在播：播放鈕顯示暫停。
  bool get playing => status.wantsToPlay;

  /// 要播、但還沒出聲：換歌、拖動後緩衝、斷線續傳。真的在出聲時
  /// [status] 是 [PlaybackStatus.playing]。
  bool get waitingForSound => playing && status != PlaybackStatus.playing;

  @override
  String toString() =>
      'PlaybackState(${track.ref.logId}, ${status.name}, '
      '$position / $duration, $error)';
}

/// 前景播放一首曲目：用提供它的插件解析串流、交給音訊後端播放。錯誤轉成
/// 錯誤分類並寫 log。佇列、臨時播放與失敗後跳下一首在
/// `queue_controller.dart`。
///
/// 兩件事分開記，畫面看到的 [PlaybackStatus] 由它們推出來（[_status]）：
///
/// - 使用者要不要聲音（[_wantsToPlay]），只看最後一次操作。解析與載入是
///   非同步的，途中按的暫停、繼續、拖動先記下來，載入完照當下的意思做。
/// - 這一首載入到哪（[_phase]），由 [_start] 往前推。
///
/// 網址過期、連線中斷由音訊後端自己換新的、接著播（[RenewStream]），這裡
/// 看不到。後端報錯或看門狗到時，從原本的位置重開一次；再壞，或後端說重開
/// 也沒用（[AudioBackendError.worthReopening]），才報
/// [PlaybackStatus.failed]。暫停中壞掉只記住位置，繼續播時才重開。
///
/// 連不上時先分清是這一首的網址壞了，還是整個沒有網路（[NetworkCheck]）；沒有
/// 網路就在原地等（[PlaybackStatus.waitingForNetwork]），不算失敗。
///
/// 預載下一首（brief〈播放〉）：佇列用 [preloadNext] 說下一首是哪首，這一首
/// 出聲後先解析它、交給後端排在後面（[AudioBackend.preload]）。播它時用同
/// 一條串流；後端已經自己接過去時聲音不斷。
class Playback extends Notifier<PlaybackState?> {
  AudioBackend? _backendOrNull;
  StreamSubscription<AudioBackendState>? _subscription;
  late final _resolver = StreamResolver(
    ask: _askPlugin,
    now: () => ref.read(playbackClockProvider)(),
  );

  /// 使用者要它播。
  bool _wantsToPlay = false;

  _Phase _phase = _Phase.none;

  /// 換一首、重開、停止都加一；做到一半發現不是自己的就放手。
  int _generation = 0;

  /// 這一次載入從哪裡開始；載入完之前拖動就改它。
  Duration _startFrom = Duration.zero;

  /// 後端正在跳的那一次；跳完之前它報的位置是舊的。每次跳都是新的物件：拖回同一
  /// 個位置也是另一次，不能比位置。
  Object? _seeking;

  /// 現在真的有聲音，與這次載入以來出過聲。
  bool _sounding = false;
  bool _sounded = false;

  bool _finished = false;

  /// 這次播放已經記進播放紀錄。暫停再繼續、緩衝、重開、等網路都是同一次；
  /// 換一首、播完重播、重啟後接著播才是新的一次。
  bool _recorded = false;

  /// 播完之後拖動了，後端還沒報離開播完：這時的播完是拖動之前的，不算。
  bool _staleEnd = false;

  /// 後端照 [_wantsToPlay] 開始播了；之後它自己停下來是系統暫停的（來電、
  /// 拔耳機，事實 K30），之前只是還沒輪到。
  bool _backendStarted = false;

  /// 系統暫停的；系統叫它繼續時跟著變回要播。
  bool _pausedBySystem = false;

  /// 重啟後還原的那首要從哪裡開始。播它（播放鈕、Toast 的重試、佇列接回
  /// 它）都從這裡開始，直到真的開始播了（任何一首）才丟掉：第一次播失敗時
  /// 再按播放仍從這裡開始。
  ({Object? item, Duration position})? _resumeFrom;

  /// 正在播的是哪一個（[playingItem]），[play] 時給的；和狀態一起換。
  Object? get item => _item;
  Object? _item;

  /// 這一首已經重開過；再壞就是失敗。順利播了 [_healthyAfter] 就還回來：
  /// 長片播了很久才出錯還救得回來，播一下就壞的也不會一直重來。
  bool _reopened = false;
  static const _healthyAfter = Duration(seconds: 30);

  Timer? _stallTimer;

  /// 等網路時的下一次檢查；解析很久時也用它看是不是沒有網路。
  Timer? _networkTimer;

  /// 從什麼時候開始等；出聲、使用者自己選了要播什麼、或不等了就清掉。
  DateTime? _waitingSince;

  /// 這次等待裡網路上次回來、重開的時間。
  DateTime? _retriedAt;

  bool _zeroDurationLogged = false;

  /// 佇列說的下一首（[preloadNext]）；沒有是 null。
  Track? _wantedNext;

  /// 解析好的下一首，與有沒有交給目前載入的這條後面。
  ({Track track, AudioStream stream})? _next;
  bool _nextHanded = false;

  /// 正在解析的下一首。
  Track? _resolvingNext;

  /// 解析過、現在不能播的下一首：不再為了預載去問，直到輪到它（[play] 照常
  /// 問），或下一首換了。
  Track? _cannotPreload;

  /// [_syncPreload] 已經排進 microtask。
  bool _preloadSyncScheduled = false;

  BackgroundTime? _backgroundTime;

  Log get _log => ref.read(logProvider);

  @override
  PlaybackState? build() {
    ref.onDispose(() {
      _subscription?.cancel();
      _stallTimer?.cancel();
      _networkTimer?.cancel();
      _backgroundTime?.end();
    });
    ref.listen(volumeProvider, (_, volume) {
      if (_backendOrNull case final backend?) _applyVolume(backend, volume);
    });
    _backgroundTime = ref.read(backgroundTimeProvider);
    // 重啟後停在上次的那首與位置、不自動播（brief〈播放〉）：後端還沒載入，
    // 按播放才解析並從這個位置開始。
    final saved = ref.read(savedQueueProvider);
    if (saved?.playing case final track?) {
      _item = playingItem(saved!.queue, saved.temporary);
      _resumeFrom = (item: _item, position: saved.position);
      return PlaybackState(
        track: track,
        status: PlaybackStatus.paused,
        position: saved.position,
      );
    }
    return null;
  }

  /// 第一次播放時才建音訊後端：沒播過就不開原生播放器。
  AudioBackend get _backend {
    if (_backendOrNull case final backend?) return backend;
    final backend = ref.read(audioBackendProvider);
    _subscription = backend.states.listen(_onBackendState);
    _applyVolume(backend, ref.read(volumeProvider));
    return _backendOrNull = backend;
  }

  void _applyVolume(AudioBackend backend, Volume volume) => unawaited(
    backend.setVolume(volume.gain).onError<Object>((error, stackTrace) {
      _log.warning(
        'Setting the volume failed',
        error: error,
        stackTrace: stackTrace,
      );
    }),
  );

  PlaybackStatus get _status {
    if (_finished) return PlaybackStatus.completed;
    if (!_wantsToPlay) return PlaybackStatus.paused;
    return switch (_phase) {
      _Phase.none => PlaybackStatus.paused,
      _Phase.resolving => PlaybackStatus.resolving,
      _Phase.waiting => PlaybackStatus.waitingForNetwork,
      _Phase.loading => PlaybackStatus.loading,
      _Phase.loaded =>
        _sounding
            ? PlaybackStatus.playing
            : _sounded
            ? PlaybackStatus.buffering
            : PlaybackStatus.loading,
    };
  }

  /// 照目前記的推出狀態送給畫面，並看要不要開看門狗。沒給的沿用。
  void _publish({Duration? position, Duration? duration}) {
    final current = state!;
    state = PlaybackState(
      track: current.track,
      stream: current.stream,
      status: _status,
      position: position ?? current.position,
      duration: duration ?? current.duration,
    );
    _watchdog();
  }

  /// 播放 [track]，取代正在播的；給了 [from] 就從那裡開始（載入後先跳過去
  /// 再播，不會先從開頭出聲），沒給而 [item]（[playingItem]）是重啟後還原的那個
  /// 就從保存的位置開始（[_resumeFrom]）。連點時只有最後一首會播。
  Future<void> play(
    Track track, {
    Duration from = Duration.zero,
    Object? item,
  }) {
    _recorded = false;
    _item = item;
    return _play(track, from: from);
  }

  /// 再試一次播不了的 [failed]，從它停下的位置。還停在那一次失敗時是同一次播放；
  /// 已經換過別首，就是重新播它。
  Future<void> retry(PlaybackState failed) => identical(state, failed)
      ? resume()
      : play(
          failed.track,
          from: failed.position,
          item: failed.track == state?.track ? _item : null,
        );

  Future<void> _play(Track track, {required Duration from}) {
    if (_resumeFrom case (:final item, :final position)
        when from == Duration.zero && item == _item) {
      from = position;
    }
    _reopened = false;
    _wantsToPlay = true;
    if (track == _cannotPreload) _cannotPreload = null;
    AudioStream? preloaded;
    if (_next case final next? when next.track == track) {
      preloaded = next.stream;
      _next = null;
    }
    final waiting = _phase == _Phase.waiting;
    _stopWaiting();
    // 還在等網路時換一首：手上有預載的就播它有的，沒有就在那首等，不問音源。
    if (waiting && preloaded == null) {
      _waitForNetwork(track, from);
      return Future.value();
    }
    return _start(track, from: from, preloaded: preloaded);
  }

  /// 從頭播 [track]：換了要播的那一個（換臨時播放、回到佇列），就算是同一首
  /// 曲目，重啟後還原的位置也不是它的。
  Future<void> playFromStart(Track track, {Object? item}) {
    _resumeFrom = null;
    return play(track, item: item);
  }

  /// 解析 [track] 的串流（給了 [preloaded] 就用它）、交給後端開、跳到
  /// [from]，再照 [_wantsToPlay] 接著播或停在那裡。
  Future<void> _start(
    Track track, {
    required Duration from,
    AudioStream? preloaded,
  }) async {
    final generation = ++_generation;
    _startFrom = from;
    _seeking = null;
    _sounding = false;
    _sounded = false;
    _finished = false;
    _staleEnd = false;
    _backendStarted = false;
    _pausedBySystem = false;
    _zeroDurationLogged = false;
    _nextHanded = false;
    _cancelWatchdog();
    _networkTimer?.cancel();

    void enter(_Phase phase, AudioStream? stream) {
      final previous = state;
      _phase = phase;
      state = PlaybackState(
        track: track,
        stream: stream,
        status: _status,
        position: _startFrom,
        // 同一首重開，長度還是它的。
        duration: previous?.track == track ? previous?.duration : null,
      );
      _watchdog();
    }

    // 解析太久、改成等網路的那一次（[_generation]）；解析還在進行。
    int? waitingAs;
    final AudioStream stream;
    if (preloaded != null) {
      stream = preloaded;
      _log.info('Playing the preloaded stream: ${track.ref.logId}');
      // 從中間開始的先停住，不要先聽到開頭。
      if (from > Duration.zero) _silence();
    } else {
      enter(_Phase.resolving, null);
      // 解析要一點時間，這段時間不該還聽到上一首。
      _silence();
      _networkTimer = Timer(
        ref.read(networkWaitProvider).slowResolve,
        () async {
          final up = await _networkUp(track);
          // 檢查途中已經解析好、在載入或播放了，就不管它。
          if (up || !_isCurrent(generation) || _phase != _Phase.resolving) {
            return;
          }
          if (!_wantsToPlay) {
            // 那次連線可能要很久才逾時；之後按播放重新問，不接到它。
            _resolver.giveUpAsking(track);
            return _putDown();
          }
          _waitForNetwork(track, _startFrom);
          waitingAs = _generation;
        },
      );
      try {
        stream = await _resolver.resolve(
          track,
          askAgain: () async {
            // 已經換了一首、在等網路或按了暫停：不用再問。
            bool wanted() => _isCurrent(generation) && _wantsToPlay;
            if (!wanted()) return false;
            if (!await _networkUp(track)) throw const NetworkAway();
            return wanted();
          },
        );
      } catch (error, stackTrace) {
        return _onBroken(
          generation,
          error,
          stackTrace,
          'Resolving a stream failed',
        );
      }
      if (waitingAs case final waiting? when _isCurrent(waiting)) {
        // 握手太慢、以為沒有網路，音源卻回應了：接著播。
        _log.info('The source answered; going on with ${track.ref.logId}');
        return _start(track, from: _startFrom, preloaded: stream);
      }
      if (!_isCurrent(generation)) return;
      _networkTimer?.cancel();
    }
    enter(_Phase.loading, stream);
    try {
      await _backend.load(stream, renew: _renewal(track, stream));
      // 跳的時候又拖到別處就再跳一次，停在最後拖到的地方。
      for (var at = Duration.zero; at != _startFrom;) {
        if (!_isCurrent(generation)) return;
        at = _startFrom;
        _seeking = Object();
        await _backend.seek(at);
      }
      if (!_isCurrent(generation)) return;
      if (_phase == _Phase.loading) _seeking = null;
      _phase = _Phase.loaded;
      if (_wantsToPlay) {
        await _backend.play();
        if (!_isCurrent(generation)) return;
        _resumeFrom = null;
      } else {
        // 換到預載的那條時播放器會照舊在播。
        _silence();
      }
    } catch (error, stackTrace) {
      return _onBroken(
        generation,
        error,
        stackTrace,
        'Loading a stream failed',
      );
    }
    _onBackendState(_backend.state);
  }

  /// 後端換 [track] 的網址用的：[stream] 不是因為過期才要換時，先看是不是整個
  /// 沒有網路，是就不問音源。被伺服器拒絕的（403）就是有網路，直接問。過期時照常問（平常不做檢查），問不到才看。
  RenewStream _renewal(Track track, AudioStream stream) {
    var current = stream;
    var away = false;
    return ({bool refused = false, bool denied = false}) async {
      final expired = current.expiresSoon(ref.read(playbackClockProvider)());
      if (!refused && (away || !expired) && !await _networkUp(track)) {
        throw const NetworkAway();
      }
      away = false;
      try {
        return current = await _resolver.renew(track, refused: denied);
      } on NetworkError {
        if (refused || await _networkUp(track)) rethrow;
        away = true;
        throw const NetworkAway();
      }
    };
  }

  /// 連得到 [track] 的音源嗎；沒有插件或插件沒宣告主機時不知道，當成連得到。
  Future<bool> _networkUp(Track track) async {
    if (!ref.mounted) return true;
    final host = await ref.read(pluginHostProvider.future);
    final domains = host.pluginFor(track.ref)?.manifest.domains ?? const [];
    final domain =
        domains.where((d) => !d.startsWith('*.')).firstOrNull ??
        domains.firstOrNull?.substring(2);
    if (domain == null || !ref.mounted) return true;
    return ref.read(networkCheckProvider).reaches(domain);
  }

  /// 停在 [track] 的 [from] 等網路，回來就從那裡重開。
  void _waitForNetwork(Track track, Duration from) {
    final generation = ++_generation;
    final previous = state;
    if (_waitingSince == null) {
      _waitingSince = ref.read(playbackClockProvider)();
      _log.info('No network; waiting to go on with ${track.ref.logId}');
      _backgroundTime?.begin(_runOutOfBackgroundTime);
    }
    _phase = _Phase.waiting;
    _startFrom = from;
    _seeking = null;
    _sounding = false;
    _sounded = false;
    _finished = false;
    _nextHanded = false;
    _silence();
    state = PlaybackState(
      track: track,
      stream: previous?.track == track ? previous?.stream : null,
      status: _status,
      position: from,
      duration: previous?.track == track ? previous?.duration : null,
    );
    _watchdog();
    unawaited(_checkNetwork(generation));
  }

  Future<void> _checkNetwork(int generation) async {
    final wait = ref.read(networkWaitProvider);
    final now = ref.read(playbackClockProvider);
    bool tooLong() =>
        now().difference(_waitingSince!).abs() >= wait.giveUpAfter;
    if (tooLong()) return _giveUpWaiting();
    final track = state!.track;
    final retried = _retriedAt;
    if (retried == null ||
        now().difference(retried).abs() >= wait.retryAtMostEvery) {
      final up = await _networkUp(track);
      if (!_isCurrent(generation)) return;
      if (up) {
        // 檢查途中睡過去的，醒來才知道等了多久。
        if (tooLong()) return _giveUpWaiting();
        _retriedAt = now();
        _reopened = false;
        // 斷網時問的那次可能要很久才逾時：重新問。
        _resolver.giveUpAsking(track);
        _log.info('The network is back; going on with ${track.ref.logId}');
        return _start(track, from: _startFrom);
      }
    }
    _networkTimer = Timer(
      wait.every,
      () => unawaited(_checkNetwork(generation)),
    );
  }

  /// 等太久了：變成暫停，位置還在。
  void _giveUpWaiting() {
    _log.info('Waited too long for the network; paused');
    _wantsToPlay = false;
    _putDown();
  }

  /// 系統不再給背景時間，App 隨即會被凍結、醒不過來接著播：停在暫停。
  void _runOutOfBackgroundTime() {
    if (_waitingSince == null || !_wantsToPlay) return;
    _log.info('No background time left to wait for the network; paused');
    _wantsToPlay = false;
    _putDown();
  }

  void _stopWaiting() {
    _networkTimer?.cancel();
    _retriedAt = null;
    if (_waitingSince == null) return;
    _waitingSince = null;
    if (state?.track case final track?) _resolver.giveUpAsking(track);
    _backgroundTime?.end();
  }

  /// 放下目前這次載入，位置留著；繼續播時從那裡重開。
  void _putDown() {
    ++_generation;
    _phase = _Phase.none;
    _seeking = null;
    _stopWaiting();
    _publish();
  }

  /// 叫後端別出聲；沒在播就不動。載入中報的「沒在播」不算：換到預載的那條時
  /// 播放器照舊在播，換完才報。
  void _silence() {
    final backend = _backendOrNull;
    if (backend == null) return;
    if (backend.state.playing ||
        backend.state.status == AudioBackendStatus.loading) {
      unawaited(backend.pause());
    }
  }

  /// 用提供 [track] 的插件解析它的串流。
  Future<AudioStream> _askPlugin(Track track, {bool refused = false}) async {
    final host = await ref.read(pluginHostProvider.future);
    final plugin = host.pluginFor(track.ref);
    if (plugin == null) throw const Unsupported();
    return plugin.resolveStream(track.ref, refused: refused);
  }

  /// 佇列的下一首換成 [track]（null 是沒有下一首）。這一首出聲後才解析
  /// 它、交給後端；換了就換掉預載。同一輪事件裡接著播的那首（例如按下一首
  /// 時佇列先換再播）照舊用原本的預載：真的改動排到 microtask 才做。
  void preloadNext(Track? track) {
    if (track == _wantedNext) return;
    _wantedNext = track;
    _cannotPreload = null;
    if (_preloadSyncScheduled) return;
    _preloadSyncScheduled = true;
    scheduleMicrotask(() {
      _preloadSyncScheduled = false;
      if (ref.mounted) _syncPreload();
    });
  }

  /// 這一首已經出聲時，讓後端排著的預載對上佇列的下一首。
  void _syncPreload() {
    // 播完停著時不排：播完的播放器收到下一條會自己接著播（決定 0151：沒有人
    // 按，就不自己出聲）。又出聲了再排。
    if (!_sounded || _finished || _phase != _Phase.loaded) return;
    final wanted = _wantedNext;
    if (_next case final next? when next.track == wanted) {
      if (_nextHanded) return;
      _nextHanded = true;
      _log.info('Preloaded the next track: ${next.track.ref.logId}');
      _handToBackend(next);
      return;
    }
    // 後端排著的是別首：先撤掉，解析期間這一首播完也不會接到它。
    _next = null;
    if (_nextHanded) _handToBackend(null);
    _nextHanded = false;
    if (wanted == null ||
        wanted == _resolvingNext ||
        wanted == _cannotPreload) {
      return;
    }
    unawaited(_resolveNext(wanted));
  }

  Future<void> _resolveNext(Track track) async {
    _resolvingNext = track;
    AudioStream? stream;
    try {
      stream = await _resolver.resolve(track);
    } catch (error) {
      // 插件宿主已經記過它的錯誤；播到它時照常解析。
      if (!ref.mounted) return;
      _log.warning('Preloading the next track failed: ${track.ref.logId}');
      // 只是沒有網路的不算，回來以後再試。
      final broken = error is! NetworkError || await _networkUp(track);
      if (broken && ref.mounted && _wantedNext == track) _cannotPreload = track;
    }
    if (!ref.mounted || _resolvingNext != track) return;
    _resolvingNext = null;
    if (stream == null || _wantedNext != track) return;
    _next = (track: track, stream: stream);
    _syncPreload();
  }

  void _handToBackend(({Track track, AudioStream stream})? next) => unawaited(
    _backend
        .preload(
          next?.stream,
          renew: next == null ? null : _renewal(next.track, next.stream),
        )
        .catchError((Object error, StackTrace stackTrace) {
          if (!ref.mounted) return; // App 關掉時改到一半。
          _log.warning(
            'Handing the preload to the audio backend failed',
            error: error,
            stackTrace: stackTrace,
          );
        }),
  );

  /// 跳到 [position]；播放中就從那裡接著播，暫停中仍是暫停。還沒載入完時
  /// 改成從那裡開始。還沒播過、或失敗的那首什麼都不做。
  Future<void> seek(Duration position) async {
    final current = state;
    if (current == null || current.status == PlaybackStatus.failed) return;
    if (position.isNegative) position = Duration.zero;
    if (_phase != _Phase.loaded) {
      // 播完之後播放器壞了：和沒壞時一樣，拖回去就接著播。
      if (_finished) return _play(current.track, from: position);
      _startFrom = position;
      if (_resumeFrom case (:final item, position: _) when item == _item) {
        _resumeFrom = (item: _item, position: position);
      }
      return _publish(position: position);
    }
    final generation = _generation;
    final seeking = _seeking = Object();
    _sounding = false;
    _staleEnd |= _finished;
    _finished = false; // 播完的又要接著播。
    _publish(position: position);
    try {
      await _backend.seek(position);
    } catch (error, stackTrace) {
      return _onBroken(generation, error, stackTrace, 'Seeking failed');
    }
    // 這期間又拖到別處：等那一次。
    if (!_isCurrent(generation) || !identical(_seeking, seeking)) return;
    _seeking = null;
    _onBackendState(_backend.state);
  }

  /// 停止：暫停後端、沒有正在播的曲目（狀態回到 null）。解析或載入到一半
  /// 的那首不會再開始播。
  Future<void> stop() => _halt(null);

  /// 停在 [track] 的開頭、不出聲，也不載入：和重啟後還原的一樣，按播放才解析
  /// 並開始。
  Future<void> stopAt(Track track, {Object? item}) {
    _item = item;
    _resumeFrom = (item: item, position: Duration.zero);
    return _halt(PlaybackState(track: track, status: PlaybackStatus.paused));
  }

  /// 放手正在播或載入的那首，狀態一次換成 [next]：畫面與系統媒體控制不會先
  /// 看到「沒有曲目」。
  Future<void> _halt(PlaybackState? next) async {
    ++_generation;
    _wantsToPlay = false;
    _phase = _Phase.none;
    _seeking = null;
    _sounding = false;
    _sounded = false;
    _finished = false;
    _recorded = false;
    _pausedBySystem = false;
    _cancelWatchdog();
    _stopWaiting();
    state = next;
    await _backendOrNull?.pause();
  }

  /// 暫停；還在解析、載入時，載入完也不播。沒在播也不是要播時什麼都不做。
  Future<void> pause() async {
    if (state?.playing != true) return;
    _wantsToPlay = false;
    _pausedBySystem = false;
    _sounding = false;
    // 等網路時暫停就不等了；之後按播放從這個位置重開。
    if (_waitingSince != null) {
      _putDown();
    } else {
      _publish();
    }
    await _backendOrNull?.pause();
  }

  /// 暫停的從停住的地方繼續，重啟後還原的那首從還原的位置開始，失敗的那首從
  /// 剛才的位置重試；播完的從頭重播。其他時候什麼都不做。
  Future<void> resume() async {
    final current = state;
    if (current == null || current.playing) return;
    if (current.status == PlaybackStatus.completed) {
      return play(current.track, item: _item);
    }
    if (_phase == _Phase.none) {
      return _play(current.track, from: current.position);
    }
    _wantsToPlay = true;
    _pausedBySystem = false;
    _backendStarted = false;
    _publish();
    if (_phase != _Phase.loaded) return; // 載入完就播。
    final generation = _generation;
    try {
      await _backend.play();
    } catch (error, stackTrace) {
      return _onBroken(generation, error, stackTrace, 'Resuming failed');
    }
    if (!_isCurrent(generation)) return;
    _resumeFrom = null;
    _onBackendState(_backend.state);
  }

  /// 迷你播放器與播放膠囊的播放鈕：要播或正在播就暫停，否則 [resume]。
  Future<void> playPause() => state?.playing ?? false ? pause() : resume();

  bool _isCurrent(int generation) => ref.mounted && generation == _generation;

  /// 第 [generation] 次載入壞了（解析、後端的錯誤、看門狗）。暫停中只記住
  /// 位置：佇列不該跳下一首、自己響起來，繼續播時再試。
  Future<void> _onBroken(
    int generation,
    Object error,
    StackTrace stackTrace,
    String programErrorMessage,
  ) async {
    if (!_isCurrent(generation)) return;
    var current = state!;
    final track = current.track;
    switch (error) {
      case NetworkAway() || AudioBackendError(networkAway: true):
        break; // 開始等的時候記一筆。
      case AudioBackendError():
        // 只記 CDN 的主機，不記簽名網址。
        _log.error(
          'Playback failed: ${error.category} (${error.detail}) '
          'for ${track.ref.logId} from ${current.stream?.url.host}',
        );
      case AppError():
        break; // 插件宿主已經記過它的錯誤。
      default:
        _log.error(programErrorMessage, error: error, stackTrace: stackTrace);
    }
    // 播完停著時也是：沒有人按，就不自己出聲（決定 0151）。
    if (!_wantsToPlay || _finished) return _putDown();
    if (error is NetworkAway ||
        error is AudioBackendError && error.networkAway) {
      return _waitForNetwork(track, current.position);
    }
    if (error is NetworkError ||
        error is AudioBackendError &&
            error.category is NetworkError &&
            !error.refused) {
      // 這一首的網址壞了，還是整個沒有網路？看的時候照舊顯示載入中。
      final checking = ++_generation;
      _phase = _Phase.resolving;
      _startFrom = current.position;
      _seeking = null;
      _sounding = false;
      _networkTimer?.cancel();
      _publish();
      final up = await _networkUp(track);
      if (!_isCurrent(checking)) return;
      if (!_wantsToPlay) return _putDown();
      if (!up) return _waitForNetwork(track, _startFrom);
      current = state!;
    }
    if (error is AudioBackendError && error.worthReopening && !_reopened) {
      _reopened = true;
      _log.info('Opening the stream again: ${track.ref.logId}');
      return _start(track, from: current.position);
    }
    ++_generation;
    _phase = _Phase.none;
    _wantsToPlay = false;
    _cancelWatchdog();
    _stopWaiting();
    // 卡住的串流之後可能自己出聲；失敗了就別讓它播。
    _silence();
    state = PlaybackState(
      track: track,
      stream: current.stream,
      status: PlaybackStatus.failed,
      position: current.position,
      duration: current.duration,
      error: switch (error) {
        AudioBackendError(:final category) => category,
        AppError() => error,
        _ => null,
      },
    );
  }

  void _onBackendState(AudioBackendState backend) {
    final current = state;
    // 別條串流的狀態：上一首遲到的，或後端已經自己接到預載的那條、還沒輪到
    // 播它。
    if (current == null || !identical(backend.stream, current.stream)) return;
    if (_phase == _Phase.loading &&
        _startFrom == Duration.zero &&
        _seeking == null &&
        backend.playing &&
        backend.status == AudioBackendStatus.ready) {
      // 換到預載的那條時接著就出聲，不等後端收拾完。
      _phase = _Phase.loaded;
    }
    // 載入完之前的由 [_start] 接。
    if (_phase != _Phase.loaded) return;
    if (backend.status == AudioBackendStatus.failed) {
      unawaited(
        _onBroken(
          _generation,
          backend.error ?? const AudioBackendError(ParseFailure(), 'failed'),
          StackTrace.current,
          'Playback failed',
        ),
      );
      return;
    }
    if (backend.playing) {
      _backendStarted = true;
      if (_pausedBySystem) {
        _pausedBySystem = false;
        _wantsToPlay = true;
      }
    } else if (_backendStarted &&
        _wantsToPlay &&
        backend.status != AudioBackendStatus.completed) {
      _wantsToPlay = false;
      _pausedBySystem = true;
    }
    if (backend.status != AudioBackendStatus.completed) _staleEnd = false;
    final wasSounding = _sounding;
    _sounding =
        _wantsToPlay &&
        _seeking == null &&
        backend.playing &&
        backend.status == AudioBackendStatus.ready;
    _sounded |= _sounding;
    _finished =
        _wantsToPlay &&
        _seeking == null &&
        !_staleEnd &&
        backend.status == AudioBackendStatus.completed;
    if (_sounding && backend.position - _startFrom >= _healthyAfter) {
      _reopened = false;
    }
    if (backend.status == AudioBackendStatus.ready &&
        backend.duration == Duration.zero &&
        !_zeroDurationLogged) {
      _zeroDurationLogged = true;
      // 事實 I4（AVPlayer 把載入失敗的項目報成 ready、長度 0）、W4。
      _log.warning(
        'Stream reported a zero duration: ${current.track.ref.logId}',
      );
    }
    _publish(
      position: _seeking == null ? backend.position : null,
      duration: backend.duration,
    );
    if (_sounding && !wasSounding) {
      _stopWaiting();
      _syncPreload();
      if (!_recorded) {
        _recorded = true;
        ref.read(playHistoryProvider.notifier).record(current.track);
      }
    }
  }

  /// 看門狗（事實 W4：一直 buffering 的串流不會報錯）：要出聲卻一直沒有
  /// 聲音，超過 [StallTimeouts] 的門檻就當成播放器卡住。解析中的不算：宿主
  /// 網路有自己的逾時。
  void _watchdog() {
    if (state?.status case PlaybackStatus.loading || PlaybackStatus.buffering) {
      if (_stallTimer != null) return;
    } else {
      return _cancelWatchdog();
    }
    final timeouts = ref.read(stallTimeoutsProvider);
    final (phase, after) = _sounded
        ? ('buffering', timeouts.playing)
        : ('starting', timeouts.starting);
    final generation = _generation;
    _stallTimer = Timer(after, () {
      _stallTimer = null;
      if (!_isCurrent(generation)) return;
      _log.warning(
        'Playback stalled: $phase for over ${after.inMilliseconds} ms: '
        '${state?.track.ref.logId}',
      );
      unawaited(
        _onBroken(
          generation,
          AudioBackendError(const NetworkError(), 'stalled while $phase'),
          StackTrace.current,
          'Playback stalled',
        ),
      );
    });
  }

  void _cancelWatchdog() {
    _stallTimer?.cancel();
    _stallTimer = null;
  }
}

/// 目前這首載入到哪。
enum _Phase {
  /// 後端手上沒有它：還沒播過、重啟後還原、暫停中壞掉、失敗。
  none,

  /// 插件正在解析。
  resolving,

  /// 沒有網路，等它回來（[Playback._checkNetwork]）；後端已經放手。
  waiting,

  /// 後端正在開、或正在跳到開始的位置。
  loading,

  /// 開好了；有沒有聲音看後端的狀態。
  loaded,
}
