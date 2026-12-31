import 'dart:async';
import 'dart:convert';

import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/core/redaction/redaction_rules.dart';
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/plugins/plugins.dart';

/// 外面的世界現在怎麼樣。假的音源、CDN、網路檢查與存檔都看它；時間都由假的
/// 時鐘推，長短照真的（連線逾時 15 秒、轉送放棄一條串流約 19 秒）。
class Outside {
  bool networkUp = true;

  /// 連得上但很慢：音源過 4 秒才回答，握手 3 秒內做不完，算連不上。
  bool slow = false;

  /// 這些歌的媒體網址都壞了（有網路也拿不到資料）。
  final dead = <TrackRef>{};

  /// 這些音源整個被擋：解析時就說 `source_blocked`。
  final blocked = <String>{};

  /// 這些音源的媒體伺服器拒絕每一個網址，換來的也拒絕。
  final refusing = <String>{};

  /// CDN 到這個時間點之前不給資料。
  Duration cdnStallsUntil = Duration.zero;

  /// 音源這一次連不上：正在問的與下一次問的那一個會逾時。
  bool sourceGlitch = false;

  /// 被擋過的音源：準備下一首時問過、知道不能播的，要等輪到它才再問（ISSUES 39）。
  final everBlocked = <String>{};

  bool bad(TrackRef ref) =>
      dead.contains(ref) ||
      blocked.contains(ref.pluginId) ||
      refusing.contains(ref.pluginId);
}

const second = Duration(seconds: 1);

/// 每一首的長度：比一種組合從頭到尾久，沒叫它播完就不會自己播完。
const songLength = Duration(minutes: 30);

class SilentLog implements Log {
  @override
  void addRedaction(String owner, RedactionRules rules) {}
  @override
  void debug(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  void info(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  void warning(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  void error(String message, {Object? error, StackTrace? stackTrace}) {}
  @override
  Future<void> close() async {}
}

class FakeCheck implements NetworkCheck {
  FakeCheck(this.outside);

  final Outside outside;

  @override
  Future<bool> reaches(String host) async {
    if (!outside.networkUp) {
      await Future<void>.delayed(second);
      return false;
    }
    if (outside.slow) {
      await Future<void>.delayed(second * 3);
      return false;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return true;
  }
}

/// 問過音源的一次。
class Asked {
  Asked(this.ref, {required this.offline});

  final TrackRef ref;

  /// 問的時候沒有網路，或還沒回答就斷了。
  bool offline;
}

class FakeHost implements PluginHost {
  FakeHost(this.outside, this.now, this.onAsk) {
    plugins = [for (final id in sources) _FakePlugin(this, id)];
  }

  static const sources = ['bili', 'tube', 'netease'];

  final Outside outside;
  final DateTime Function() now;
  final void Function(Asked asked) onAsk;

  /// 每首最近一次逾時的。
  final timedOut = <TrackRef, Asked>{};
  int _urls = 0;

  @override
  late List<Plugin> plugins;

  @override
  Plugin? pluginFor(TrackRef ref) =>
      plugins.where((p) => p.manifest.id == ref.pluginId).firstOrNull;

  @override
  Future<void> close() async {}
}

class _FakePlugin implements Plugin {
  _FakePlugin(this._host, String id) : manifest = _manifests[id]!;

  static final _manifests = {
    for (final id in FakeHost.sources)
      id: PluginManifest.parse(
        jsonEncode({
          'id': id,
          'name': id,
          'version': '1.0.0',
          'capabilities': ['resolveStream'],
          'domains': ['api.$id.example'],
          'mediaDomains': ['cdn.$id.example'],
        }),
      ),
  };

  final FakeHost _host;

  @override
  final PluginManifest manifest;

  @override
  Future<AudioStream> resolveStream(
    TrackRef ref, {
    bool refused = false,
  }) async {
    final outside = _host.outside;
    final asked = Asked(ref, offline: !outside.networkUp);
    _host.onAsk(asked);
    Future<Never> timeOut() async {
      await Future<void>.delayed(const Duration(milliseconds: 14700));
      _host.timedOut[ref] = asked;
      throw const NetworkError();
    }

    await Future<void>.delayed(const Duration(milliseconds: 300));
    // 斷網時發出的，網路回來了也救不回那條連線。
    asked.offline |= !outside.networkUp;
    if (asked.offline) return timeOut();
    if (outside.sourceGlitch) {
      outside.sourceGlitch = false;
      return timeOut();
    }
    if (outside.slow) {
      await Future<void>.delayed(const Duration(milliseconds: 3700));
    }
    if (outside.blocked.contains(ref.pluginId)) throw const SourceBlocked();
    return AudioStream(
      url: Uri.parse(
        'https://cdn.${ref.pluginId}.example/${ref.trackId}?n=${_host._urls++}',
      ),
      // 知道有效期的才會被記住再用：三個音源兩種都有。
      expiresAt: ref.pluginId == 'bili'
          ? null
          : _host.now().add(const Duration(hours: 6)),
      blockedIfRefused: refused,
    );
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// [stream] 是哪一首的（[_FakePlugin] 給的網址）。
TrackRef trackOf(AudioStream stream) => TrackRef(
  pluginId: stream.url.host.split('.')[1],
  trackId: stream.url.pathSegments.last,
);

class _Item {
  _Item(this.stream, this.renew);

  final AudioStream stream;
  final RenewStream? renew;

  /// 手上這條網址；換過就和 [stream] 不一樣。
  late AudioStream using = stream;

  /// 正在換網址。
  bool renewing = false;
  TrackRef get ref => trackOf(stream);
}

/// 照 [AudioBackend] 的約定、會跟著假時鐘往前播的播放器。和 `RelayedBackend`
/// 一樣：斷網後手上的先播完才報沒有網路；被取代的載入直接回來；播完就不收
/// 下一首；準備好的下一首自己接上，先報播完。
class FakePlayer implements AudioBackend {
  FakePlayer(
    this.outside, {
    required this.elapsed,
    required this.onSound,
    required this.onEnd,
    this.supersededLoadsHang = false,
  });

  final Outside outside;
  final Duration Function() elapsed;

  /// 開始出聲。
  final void Function() onSound;

  /// 目前這條自然播完，在報出去之前。
  final void Function() onEnd;

  /// ISSUES 49：被取代的載入不回來。
  final bool supersededLoadsHang;

  /// 手上先抓好多少。
  static const _ahead = Duration(seconds: 10);

  final _states = StreamController<AudioBackendState>.broadcast();
  @override
  AudioBackendState state = const AudioBackendState();
  @override
  Stream<AudioBackendState> get states => _states.stream;

  _Item? _item;
  _Item? _next;
  int _loads = 0;
  int _turn = 0;

  /// 原生的播放器在不在播：換到準備好的那條時，[state] 先報沒在播，它其實照舊
  /// 在播，換完才看得到。
  bool _running = false;
  Duration _buffered = Duration.zero;
  bool _filling = false;
  Timer? _tick;
  bool _disposed = false;

  bool get audible => state.playing && state.status == AudioBackendStatus.ready;

  bool get stopped => state.status == AudioBackendStatus.failed;

  /// 手上的網址是被拒之後換來的：再被拒就是整個音源被擋。
  bool get onLastUrl => _item?.using.blockedIfRefused ?? false;

  TrackRef? get playingRef => _item?.ref;
  TrackRef? get preparedRef => _next?.ref;

  void _emit(AudioBackendState next) {
    if (_disposed) return;
    final was = audible;
    state = next;
    _states.add(next);
    if (audible && !was) onSound();
    if (audible) {
      _tick ??= Timer.periodic(second, (_) => _advance());
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  bool get _flowing =>
      outside.networkUp &&
      elapsed() >= outside.cdnStallsUntil &&
      !outside.dead.contains(_item?.ref);

  void _advance() {
    if (_flowing) _buffered = _ahead;
    if (_buffered <= Duration.zero) {
      _emit(state.copyWith(status: AudioBackendStatus.buffering));
      unawaited(_fill());
      return;
    }
    _buffered -= second;
    final position = state.position + second;
    if (position >= songLength) return finish();
    _emit(state.copyWith(position: position));
  }

  /// 目前這條自然播完。
  void finish() {
    onEnd();
    _emit(
      state.copyWith(
        status: AudioBackendStatus.completed,
        position: songLength,
      ),
    );
    if (_next != null) _moveOn();
  }

  void _moveOn() {
    _item = _next;
    _next = null;
    _buffered = _ahead;
    _emit(
      AudioBackendState(
        stream: _item!.stream,
        status: AudioBackendStatus.buffering,
        playing: true,
      ),
    );
    _emit(
      state.copyWith(
        status: AudioBackendStatus.ready,
        duration: () => songLength,
      ),
    );
  }

  /// 拿目前這條的資料，拿到就可以播；拿不到就照 `RelayedBackend` 報失敗。
  Future<void> _fill() async {
    if (_filling) return;
    _filling = true;
    final item = _item!;
    try {
      final error = await _fetch(item);
      if (!identical(item, _item) || _disposed) return;
      if (error != null) return fail(error);
      _buffered = _ahead;
      if (state.status == AudioBackendStatus.buffering) {
        _emit(state.copyWith(status: AudioBackendStatus.ready));
      }
    } finally {
      _filling = false;
    }
    if (state.status == AudioBackendStatus.buffering) unawaited(_fill());
  }

  Future<AudioBackendError?> _fetch(_Item item) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    for (var since = elapsed(); ;) {
      if (!identical(item, _item) || _disposed) return null;
      if (state.error case final error?) return error; // 途中已經報過失敗。
      final waited = elapsed() - since;
      if (!outside.networkUp) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (outside.networkUp || _disposed) continue;
        try {
          item.using = await item.renew!();
          continue;
        } on NetworkAway {
          return const AudioBackendError.networkAway();
        } on AppError catch (error) {
          return AudioBackendError(error, 'renew', worthReopening: false);
        } on Object {
          if (_disposed) return null;
          rethrow;
        }
      }
      if (outside.refusing.contains(item.ref.pluginId)) {
        final error = await _refused(item);
        if (error != null) return error;
      }
      if (outside.dead.contains(item.ref)) {
        if (waited >= const Duration(seconds: 19)) {
          return const AudioBackendError(
            NetworkError(),
            'no data',
            worthReopening: false,
          );
        }
      } else if (elapsed() >= outside.cdnStallsUntil) {
        return null;
      }
      await Future<void>.delayed(second);
    }
  }

  /// 伺服器拒絕了手上的網址：換一條，換來的還被拒就是整個音源被擋。
  Future<AudioBackendError?> _refused(_Item item) async {
    if (item.renewing) return null;
    item.renewing = true;
    try {
      while (identical(item, _item) &&
          state.status != AudioBackendStatus.failed &&
          !_disposed) {
        final last = item.using.blockedIfRefused;
        if (last) {
          return const AudioBackendError(
            SourceBlocked(),
            'status 403',
            worthReopening: false,
            refused: true,
          );
        }
        item.using = await item.renew!(refused: true, denied: true);
        if (!outside.refusing.contains(item.ref.pluginId)) return null;
      }
      return null;
    } on NetworkError {
      return null; // 現在問不到音源：不算壞了，照沒有資料的繼續試。
    } on AppError catch (error) {
      return AudioBackendError(
        error,
        'renew',
        worthReopening: false,
        refused: true,
      );
    } on Object {
      if (_disposed) return null; // App 關掉了，問到一半的不算。
      rethrow;
    } finally {
      item.renewing = false;
    }
  }

  /// 伺服器拒絕目前的網址一次。
  Future<void> refuse() async {
    final item = _item;
    if (item == null || state.status == AudioBackendStatus.failed) return;
    if (item.renewing) return; // 同一條一次只換一次。
    final error = await _refused(item);
    if (error != null && identical(item, _item)) fail(error);
  }

  void fail(AudioBackendError error) {
    if (state.status == AudioBackendStatus.failed) return;
    _running = false;
    _emit(
      state.copyWith(
        status: AudioBackendStatus.failed,
        playing: false,
        error: () => error,
      ),
    );
  }

  @override
  Future<void> load(AudioStream stream, {RenewStream? renew}) async {
    if (identical(stream, _item?.stream) &&
        state.status != AudioBackendStatus.failed) {
      return;
    }
    final load = ++_loads;
    ++_turn;
    final switching = identical(stream, _next?.stream);
    if (!switching) _running = false;
    final item = _item = switching ? _next! : _Item(stream, renew);
    _next = null;
    _emit(
      AudioBackendState(stream: stream, status: AudioBackendStatus.loading),
    );
    AudioBackendError? error;
    if (switching) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    } else {
      error = await _fetch(item);
    }
    if (load != _loads) {
      return supersededLoadsHang ? Completer<void>().future : null;
    }
    error ??= state.error;
    if (error != null) {
      fail(error);
      throw error;
    }
    _buffered = _ahead;
    _emit(
      state.copyWith(
        status: AudioBackendStatus.ready,
        // 換到準備好的那條時，播放器照舊在播。
        playing: _running,
        duration: () => songLength,
      ),
    );
  }

  @override
  Future<void> preload(AudioStream? stream, {RenewStream? renew}) async {
    if (identical(stream, _next?.stream)) return;
    _next = null;
    final onTopOf = _item;
    if (stream == null || onTopOf == null) return;
    if (state.status == AudioBackendStatus.loading ||
        state.status == AudioBackendStatus.failed ||
        // 播完就不收：收了會自己接著播（ISSUES 25）。
        state.status == AudioBackendStatus.completed) {
      return;
    }
    _next = _Item(stream, renew);
  }

  @override
  Future<void> play() async {
    final turn = ++_turn;
    await null;
    if (turn == _turn && state.status != AudioBackendStatus.failed) {
      _running = true;
      _emit(state.copyWith(playing: true));
    }
  }

  @override
  Future<void> pause() async {
    ++_turn;
    await null;
    _running = false;
    if (state.playing) _emit(state.copyWith(playing: false));
  }

  @override
  Future<void> seek(Duration position) async {
    final load = _loads;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (load != _loads || state.status == AudioBackendStatus.failed) return;
    _buffered = Duration.zero;
    final ready = _flowing;
    if (ready) _buffered = _ahead;
    _emit(
      state.copyWith(
        position: position,
        status: ready ? AudioBackendStatus.ready : AudioBackendStatus.buffering,
      ),
    );
    if (!ready) unawaited(_fill());
  }

  /// 系統（來電、拔耳機）停掉或接回聲音。
  void bySystem({required bool playing}) {
    _running = playing;
    _emit(state.copyWith(playing: playing));
  }

  @override
  Future<void> setVolume(double gain) async {}

  @override
  Future<void> dispose() async {
    _disposed = true;
    _tick?.cancel();
    await _states.close();
  }
}

/// 記憶體裡的存檔。和真的一樣只寫和 `stored` 不同的部分，所以呼叫的人記錯
/// 「已經寫好的」時，讀回來的也會錯；一筆是一次交易。
class FakeStore implements QueueStore {
  FakeStore(this.onWrite);

  /// 關掉 App 再開：接著用磁碟上的，[old] 寫到一半的整筆不算（交易）。
  FakeStore.reopen(FakeStore old)
    : onWrite = old.onWrite,
      failNext = old.failNext,
      _entries = old._entries,
      _original = old._original,
      _state = old._state,
      _resumeBefore = old._resumeBefore,
      _temporary = old._temporary,
      _temporaryPosition = old._temporaryPosition {
    old._closed = true;
  }

  bool _closed = false;

  final void Function(SavedQueue next) onWrite;

  /// 下一筆寫 2 秒之後失敗。
  bool failNext = false;

  /// 最近一筆失敗了；之後寫成就清掉。
  SavedQueue? failed;

  List<QueueEntry> _entries = const [];
  List<int>? _original;
  ({int? current, int nextId, Repeat repeat, Duration position})? _state;
  int? _resumeBefore;
  TemporaryPlay? _temporary;
  Duration _temporaryPosition = Duration.zero;

  static ({int? current, int nextId, Repeat repeat, Duration position})
  _stateOf(SavedQueue s) => (
    current: s.queue.current?.id,
    nextId: s.queue.nextEntryId,
    repeat: s.queue.repeat,
    position: s.temporary == null ? s.position : Duration.zero,
  );

  @override
  Future<void> write(SavedQueue next, {SavedQueue? stored}) async {
    if (_closed) return;
    onWrite(next);
    if (failNext) {
      failNext = false;
      failed = next;
      await Future<void>.delayed(second * 2);
      throw StateError('disk full');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (_closed) return;
    failed = null;
    if (stored == null ||
        !identical(stored.queue.entries, next.queue.entries) ||
        !identical(stored.queue.originalOrder, next.queue.originalOrder)) {
      _entries = next.queue.entries;
      _original = next.queue.originalOrder;
    }
    if (stored == null || _stateOf(stored) != _stateOf(next)) {
      _state = _stateOf(next);
    }
    if (stored == null ||
        stored.queue.resumeBefore != next.queue.resumeBefore) {
      _resumeBefore = next.queue.resumeBefore;
    }
    if (stored == null || !identical(stored.temporary, next.temporary)) {
      _temporary = next.temporary;
      _temporaryPosition = next.position;
    } else if (stored.position != next.position) {
      _temporaryPosition = next.position;
    }
  }

  @override
  Future<SavedQueue?> load({
    void Function(Object error)? onUnreadableTemporary,
  }) async => read();

  /// 對不起來時丟 [FormatException]，和真的一樣。
  SavedQueue? read() {
    final state = _state;
    if (state == null) return null;
    final temporary = _temporary;
    return SavedQueue(
      Queue.restore(
        entries: _entries,
        currentEntryId: state.current,
        nextEntryId: state.nextId,
        repeat: state.repeat,
        originalOrder: _original,
        resumeBefore: _resumeBefore,
      ),
      temporary == null ? state.position : _temporaryPosition,
      temporary: temporary == null
          ? null
          : TemporaryPlay.restore(
              group: temporary.group,
              index: temporary.index,
              stopEntryId: temporary.stopEntryId,
            ),
    );
  }

  @override
  Future<void> clear() async {}
}

class FakeSettingsStore implements SettingsStore {
  final saved = <String, String>{};

  @override
  Future<Map<String, String>> load() async => saved;

  @override
  Future<void> write(String key, String value) async => saved[key] = value;
}

class FakeHistoryStore implements PlayHistoryStore {
  @override
  int get keep => 10000;

  @override
  Future<List<Track>> recent(int limit) async => const [];

  @override
  Future<List<({Track track, DateTime at})>> heard(int limit) async => const [];

  @override
  Future<void> record(Track track, DateTime at) =>
      Future.delayed(const Duration(milliseconds: 20));

  @override
  Future<void> clear() async {}
}

class FakeBackgroundTime implements BackgroundTime {
  void Function()? expire;

  @override
  void begin(void Function() onExpired) => expire = onExpired;

  @override
  void end() => expire = null;
}
