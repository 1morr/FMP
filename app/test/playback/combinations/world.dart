import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';

import 'fakes.dart';

/// 不管在哪個階段做什麼都要成立的事。
enum Rule {
  sameTrack('沒有人按就不換歌，歌沒壞就不說播不了'),
  quiet('暫停、停止之後不出聲；出聲的是畫面上那首'),
  samePosition('位置不無故改變'),
  finishes('每個操作都會結束，沒有漏接的錯誤'),
  goesOn('想播、有網路、歌沒壞，就會播，不會自己停'),
  honest('畫面說在播就真的在出聲，反過來也是'),
  keepsOrder('試聽時排到前面再關隨機，後面接的還是原本要接的那首'),
  saved('存下的是做完操作的完整狀態，重開接得上'),
  prepared('穩定播放時，下一首已經準備好'),
  stopsWhenBlocked('整個音源被擋就停在那首，按播放才再試');

  const Rule(this.text);

  final String text;
}

class Violation {
  Violation(this.rule, this.expected, this.actual, {this.issue});

  final Rule rule;
  final String expected;
  final String actual;

  /// 看得出是哪個已知問題（`docs/ISSUES.md` 的編號）時才有。
  final int? issue;

  @override
  String toString() =>
      '違反規則 ${rule.index + 1}「${rule.text}」\n'
      '  期待：$expected\n'
      '  實際：$actual';
}

/// 這張票找到、編號是 docs/ISSUES.md 的。
const endedThenBroke = 59;
const leftWhileSwitching = 60;
const placeOfAnotherEntry = 61;
const draggedBack = 62;
const placeOfSameSong = 63;

/// 正在播的是哪一個：試聽的那組與第幾個，否則佇列的那一格。同一首歌排兩次算
/// 兩個。
typedef Playing = ({List<Track>? group, int? at, Track track});

/// App 的播放核心（真的 [Playback]、[QueueController]、[QueueSaver]）接上假的外面
/// （`fakes.dart`），加上一個旁觀者：只從公開的狀態與「按了什麼」推出現在該是
/// 哪一首、該不該出聲、該在哪個位置，對不上就記進 [violations]。
class World {
  World(this.async, {this.supersededLoadsHang = false}) {
    host = FakeHost(outside, _now, _onAsk);
    store = FakeStore(_onWrite);
    _open(null);
  }

  final FakeAsync async;
  final bool supersededLoadsHang;
  final outside = Outside();
  late final FakeHost host;
  late FakeStore store;
  late FakePlayer player;
  late FakeBackgroundTime background;
  late ProviderContainer _container;

  final violations = <Violation>[];

  /// 想出聲：使用者最後按的是播放，之後也沒有正當理由停下。
  bool wants = false;

  /// 該在的位置。
  Duration _place = Duration.zero;

  Playing? _playing;

  /// 自然播完、播不了跳過：各准換一次歌。
  int _mayMoveOn = 0;

  /// 自然播完：可以回到開頭（單曲循環、按播放重播）。
  bool _mayStartOver = false;
  bool _pressing = false;
  bool _systemPaused = false;
  Duration? _waitingSince;
  bool _outOfBackgroundTime = false;

  /// 停著、還沒載入的那首（重開後還原的，或 `stopAt` 停在開頭的），之後還沒播過任何
  /// 一首：接回它時從那個位置開始（文件寫明）。
  ({Playing playing, Duration position})? _parked;

  /// 播放器自己出錯過幾次；第一次會重開，再錯才算播不了。
  final _playerErrors = <TrackRef, int>{};

  /// 因為音源被擋而停住；按了什麼就清掉。
  TrackRef? _stoppedByBlock;
  final _running = <String>[];

  /// 還沒跳完的拖動。載入途中拖的馬上就回來，其實要等載入完才跳，另外記。
  final _seeking = <Duration>[];
  final _seekingAfterLoad = <Duration>[];

  /// 還沒跳完時拖走又拖回同一個位置：畫面會閃到這些位置（[draggedBack]）。
  final _draggedBack = <Duration>{};

  bool _flashesTo(Duration position) => _draggedBack.any(
    (to) => (to - position).abs() < const Duration(milliseconds: 1500),
  );

  static bool _loads(PlaybackStatus? status) =>
      status == PlaybackStatus.resolving || status == PlaybackStatus.loading;

  /// 存檔看得到的播放狀態變過幾次，與開始寫最近一筆時的樣子。
  int _changes = 0;
  int? _changesAtWrite;
  String? _liveAtWrite;

  /// 播完之後播放器才出錯。
  bool _brokeAfterEnd = false;

  /// 換到準備好的那首、還沒換完時，又按了別的。
  bool _pressedWhileSwitching = false;

  Duration get elapsed => async.elapsed;
  DateTime _now() => DateTime.utc(2027, 1, 15, 8).add(async.elapsed);

  // --- 公開的介面 ---

  PlaybackState? get state => _container.read(playbackProvider);
  Queue get queue => _container.read(queueProvider);
  TemporaryPlay? get temporary => _container.read(temporaryPlayProvider);
  Playback get playback => _container.read(playbackProvider.notifier);
  QueueController get controller => _container.read(queueProvider.notifier);
  Object? get startingSource => _container.read(startingSourceProvider);
  PlaybackFailure? get failure => _container.read(playbackFailureProvider);
  PlaybackStatus? get status => state?.status;

  void _open(SavedQueue? saved) {
    background = FakeBackgroundTime();
    player = FakePlayer(
      outside,
      elapsed: () => async.elapsed,
      onSound: _onSound,
      onEnd: _onEnd,
      supersededLoadsHang: supersededLoadsHang,
    );
    _container = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(SilentLog()),
        pluginHostProvider.overrideWith((_) => host),
        audioBackendProvider.overrideWithValue(player),
        networkCheckProvider.overrideWithValue(FakeCheck(outside)),
        backgroundTimeProvider.overrideWithValue(background),
        playbackClockProvider.overrideWithValue(_now),
        savedQueueProvider.overrideWithValue(saved),
        queueStoreProvider.overrideWithValue(store),
        playHistoryStoreProvider.overrideWithValue(FakeHistoryStore()),
        queueRandomProvider.overrideWithValue(Random(7)),
      ],
      retry: (_, _) => null,
    );
    _container.listen(queueProvider, (_, _) => _onPlayingChanged());
    _container.listen(temporaryPlayProvider, (_, _) => _onPlayingChanged());
    _container.listen(playbackFailureProvider, (_, f) => _onFailure(f!));
    _container.listen(playbackProvider, (_, s) => _onState(s));
    _playing = _current();
  }

  void violate(Rule rule, String expected, String actual, {int? issue}) {
    issue ??= _soundLeftBehind
        ? leftWhileSwitching
        : _brokeAfterEnd
        ? endedThenBroke
        : null;
    violations.add(Violation(rule, expected, actual, issue: issue));
  }

  /// 換歌途中又換走，前一次播的還在響（[leftWhileSwitching]）：出聲的不是畫面上的
  /// 那條串流（同一首歌再播一次也是另一條），而且還沒進入「等網路」。進了還響，或
  /// 響的就是畫面那條，是別的錯。
  bool get _soundLeftBehind =>
      _pressedWhileSwitching &&
      !identical(player.state.stream, state?.stream) &&
      status != PlaybackStatus.waitingForNetwork;

  Playing? _current() {
    if (temporary case final t?) {
      return (group: t.group, at: t.index, track: t.track);
    }
    final entry = queue.current;
    return entry == null
        ? null
        : (group: null, at: entry.id, track: entry.track);
  }

  static bool _same(Playing? a, Playing? b) =>
      identical(a?.group, b?.group) && a?.at == b?.at;

  // --- 旁觀 ---

  void _onPlayingChanged() {
    final now = _current();
    final before = _playing;
    if (_same(before, now)) return;
    _playing = now;
    _known = Duration.zero;
    _leftTemporary = before?.group != null && now != null && now.group == null;
    _leftSameSong = _leftTemporary && before!.track == now!.track;
    if (_pressing) return;
    if (_mayMoveOn == 0) {
      violate(Rule.sameTrack, '還是 ${_name(before)}', '自己換到 ${_name(now)}');
    }
    _mayMoveOn = 0;
    _mayStartOver = false;
    _place = Duration.zero;
    if (before?.group != null) _parked = null;
    // 試聽完回到播過的那首時停著（決定 0151）。
    if (_stopEntry != null && now?.group == null && now?.at == _stopEntry) {
      wants = false;
      _parked = (playing: now!, position: Duration.zero);
    }
    _stopEntry = temporary?.stopEntryId;
  }

  int? _stopEntry;

  /// 目前這首是試聽完回來的；與試聽的就是同一首。
  bool _leftTemporary = false;
  bool _leftSameSong = false;

  static String _name(Playing? p) => p == null ? '沒有歌' : p.track.title;

  void _onSound() {
    if (!wants) {
      violate(
        Rule.quiet,
        '停著，沒有聲音',
        '${player.playingRef?.trackId} 自己出聲了（畫面：${status?.name}）',
      );
      wants = true; // 記一次就好。
    }
    _waitingSince = null;
  }

  void _onEnd() {
    _mayMoveOn = 1;
    _mayStartOver = true;
    _place = songLength;
  }

  void _onState(PlaybackState? s) {
    if (s != null && _positionKnown(s.status)) _changes++;
    // 佇列先聽到、已經又換過了：看最新的那次。
    if (s == null || !identical(s, state)) return;
    if (s.status == PlaybackStatus.waitingForNetwork) {
      _waitingSince ??= elapsed;
    }
    if (s.status == PlaybackStatus.playing) {
      _parked = null;
      _pressedWhileSwitching = player.switching;
    }
    final playing = _playing;
    if (playing == null || s.track != playing.track) return;
    final place = _place;
    final off = s.position - place;
    if (off.abs() > const Duration(milliseconds: 1500)) {
      if (_mayStartOver && s.position < second * 2) {
        _mayStartOver = false;
      } else if (_parked case (playing: final parked, :final position)
          when _same(parked, playing) && s.position == position) {
        // 還沒播過就接回停著的那首。
      } else {
        violate(
          Rule.samePosition,
          '${s.track.title} 在 ${_time(place)}',
          '變成 ${_time(s.position)}（${s.status.name}）',
          issue: switch (_parked) {
            (playing: final parked, :final position)
                when parked.track == playing.track &&
                    // 試聽的和佇列的是同一首時分得清（票 074 修過），不算這一條。
                    playing.group == null &&
                    !_leftTemporary &&
                    position == s.position =>
              placeOfAnotherEntry,
            _ => _flashesTo(s.position) ? draggedBack : null,
          },
        );
      }
    }
    _place = s.position;
    if (_positionKnown(s.status)) {
      _known = s.status == PlaybackStatus.completed
          ? Duration.zero
          : s.position;
    }
  }

  /// 存檔看得到的位置：取得網址、載入與播不了時沿用上次的（文件寫明）。
  Duration _known = Duration.zero;

  static bool _positionKnown(PlaybackStatus status) => switch (status) {
    PlaybackStatus.resolving ||
    PlaybackStatus.loading ||
    PlaybackStatus.failed => false,
    _ => true,
  };

  void _onFailure(PlaybackFailure f) {
    final ref = f.state.track.ref;
    final isBlock = f.state.error is SourceBlocked;
    final moves =
        f.outcome == FailureOutcome.skipped ||
        f.outcome == FailureOutcome.returnedToQueue;
    // 有網路時問音源、重問過還是沒回應，也算真的播不了。
    final noAnswer = host.timedOut[ref]?.offline == false;
    if (!outside.bad(ref) &&
        (_playerErrors[ref] ?? 0) < 2 &&
        !noAnswer &&
        !_refusedTwice.contains(ref)) {
      violate(Rule.sameTrack, '${ref.trackId} 沒壞，等得到就會播', '說它播不了：$f');
    }
    if (isBlock && moves) {
      violate(Rule.stopsWhenBlocked, '停在 ${ref.trackId}', '換掉了：$f');
    }
    // 佇列是空的，試聽的停下就不算試聽了。
    if (moves || temporary != null && queue.current == null) _mayMoveOn = 1;
    // 列表循環而只有一首時，跳到的還是它。
    if (moves) {
      _mayStartOver = true;
    } else {
      wants = false;
      if (isBlock) _stoppedByBlock = ref;
    }
  }

  void _onAsk(Asked asked) {
    if (asked.ref == _stoppedByBlock && !_pressing) {
      violate(Rule.stopsWhenBlocked, '停住之後不再問音源', '又問了 ${asked.ref.trackId}');
    }
  }

  void _onWrite(SavedQueue next) {
    _changesAtWrite = _changes;
    _liveAtWrite = describe(queue, temporary);
    final writing = describe(next.queue, next.temporary);
    if (writing != _liveAtWrite) {
      violate(Rule.saved, '一次存下做完的樣子：$_liveAtWrite', '存了做到一半的：$writing');
    }
  }

  // --- 做事 ---

  /// 使用者按了什麼。[press] 同步的部分就該換好歌；[wants] 與 [place] 是按下之後
  /// 該有的（不給就照舊）。
  void press(
    String name,
    Future<void>? Function() press, {
    bool? wants,
    Duration? place,
    Duration? seekTo,
  }) {
    _pressedWhileSwitching |= player.switching;
    if (wants != null) {
      _brokeAfterEnd = false;
      this.wants = wants;
      _systemPaused = false;
      _waitingSince = null;
      _outOfBackgroundTime = false;
    }
    if (place != null) _place = place;
    // 按播放才再試；別的操作沒有讓它再播，就照舊不能問。
    if (wants ?? false) _stoppedByBlock = null;
    final before = _playing;
    final loading = _loads(status);
    _pressing = true;
    final done = press();
    _pressing = false;
    if (!_same(before, _playing)) {
      _mayMoveOn = 0;
      _mayStartOver = false;
    }
    _stopEntry = temporary?.stopEntryId;
    // 開始試聽、從試聽回來都是從頭播，停著的位置作廢。
    if (wants == true &&
        place == Duration.zero &&
        (before?.group != null || _playing?.group != null)) {
      _parked = null;
    }
    if (wants == false && place != null) {
      _parked = switch (_playing) {
        final playing? => (playing: playing, position: place),
        null => _parked, // 清空了：之後再加回同一首，看得出是不是接到它。
      };
    }
    if (done == null) return;
    if (seekTo != null) {
      // 還沒跳完的裡面已經有同一個位置，中間又拖過別處。
      final pending = [..._seekingAfterLoad, ..._seeking];
      if (pending.contains(seekTo) && pending.last != seekTo) {
        _draggedBack.addAll(pending.skip(pending.indexOf(seekTo)));
      }
      if (loading) {
        _seekingAfterLoad.add(seekTo);
      } else {
        _seeking.add(seekTo);
        unawaited(done.whenComplete(() => _seeking.remove(seekTo)));
      }
    }
    final running = '$name（第 ${elapsed.inMilliseconds} 毫秒）';
    _running.add(running);
    unawaited(done.whenComplete(() => _running.remove(running)));
  }

  /// 系統（來電）停掉聲音。
  void systemPauses() {
    if (!player.audible || status != PlaybackStatus.playing) return;
    wants = false;
    _systemPaused = true;
    player.bySystem(playing: false);
  }

  void systemResumes() {
    if (!_systemPaused || status != PlaybackStatus.paused) return;
    if (player.state.status != AudioBackendStatus.ready) return;
    _systemPaused = false;
    wants = true;
    player.bySystem(playing: true);
  }

  /// 媒體伺服器拒絕手上的網址。換過一條又被拒，就是整個音源被擋。
  void serverRefuses() {
    // 停住的不會再向伺服器要東西。
    if (player.playingRef != state?.track.ref ||
        player.stopped ||
        status == PlaybackStatus.failed) {
      return;
    }
    if (player.onLastUrl) {
      _refusedTwice.add(player.playingRef!);
      outside.everBlocked.add(player.playingRef!.pluginId);
    }
    unawaited(player.refuse());
  }

  final _refusedTwice = <TrackRef>{};

  void playerBreaks() {
    final ref = player.playingRef;
    if (ref == null || player.state.status == AudioBackendStatus.failed) return;
    _brokeAfterEnd |= status == PlaybackStatus.completed;
    _playerErrors.update(ref, (n) => n + 1, ifAbsent: () => 1);
    player.fail(const AudioBackendError(ParseFailure(), 'the player broke'));
  }

  void backgroundTimeRunsOut() {
    final expire = background.expire;
    if (expire == null) return;
    _outOfBackgroundTime = true;
    expire();
  }

  /// 過 [time]，每秒對一次。
  void run(Duration time) {
    async.flushMicrotasks();
    _audit();
    for (var left = time; left > Duration.zero; left -= second) {
      async.elapse(left < second ? left : second);
      _audit();
    }
  }

  /// 上一次對的時候也對不上的事：換歌與載入的那一瞬間不算。
  final _odd = <String, Duration>{};

  void _lasting(String key, bool odd, void Function() report) {
    if (!odd) {
      _odd.remove(key);
    } else if (elapsed - (_odd[key] ??= elapsed) >= second) {
      _odd[key] = elapsed + const Duration(days: 1); // 記一次就好。
      report();
    }
  }

  void _audit() {
    if (_seeking.isEmpty && !_loads(status)) {
      _seekingAfterLoad.clear();
      _draggedBack.clear();
    }
    final s = state;
    if (s == null) return;
    if (wants && s.status == PlaybackStatus.completed) wants = false;
    if (wants && s.status == PlaybackStatus.paused) {
      final since = _waitingSince;
      final waitedLong =
          since != null && elapsed - since >= const Duration(minutes: 9);
      if (waitedLong || _outOfBackgroundTime) wants = false;
    }
    if (s.status == PlaybackStatus.paused || s.status.wantsToPlay) {
      _lasting('stopped', wants != s.playing, () {
        violate(
          wants ? Rule.goesOn : Rule.quiet,
          wants ? '想播就不會自己停' : '停著',
          '畫面是 ${s.status.name}',
        );
      });
    }
    final playing = _playing;
    _lasting('track', playing != null && playing.track != s.track, () {
      violate(Rule.sameTrack, '畫面是 ${_name(playing)}', '是 ${s.track.title}');
    });
    _lasting('sound', player.audible && player.playingRef != s.track.ref, () {
      violate(
        Rule.quiet,
        '出聲的是 ${s.track.title}',
        '是 ${player.playingRef?.trackId}',
      );
    });
    final waiting = s.status == PlaybackStatus.waitingForNetwork;
    _lasting('waiting', waiting && player.audible, () {
      violate(
        Rule.quiet,
        '在等網路，沒有聲音',
        '${player.playingRef?.trackId} 還在出聲（畫面：${s.track.title}）',
      );
    });
    final says = s.status == PlaybackStatus.playing;
    _lasting('honest', says != player.audible, () {
      violate(
        Rule.honest,
        says ? '畫面說在播，就有聲音' : '畫面是 ${s.status.name}，就沒有聲音',
        says ? '沒有聲音' : '在出聲',
      );
    });
  }

  /// 目前這首停著、還沒載入時，停在哪裡；不是就是 null。
  Duration? get parkedAt => switch (_parked) {
    (:final playing, :final position) when _same(playing, _playing) => position,
    _ => null,
  };

  /// 停著的那首還沒播就拖了：之後接回它就從拖到的地方。
  void parkedMovesTo(Duration position) {
    final parked = _parked;
    // App 只看是不是同一首歌（[placeOfAnotherEntry]），這裡跟著它才認得出來。
    if (parked == null || parked.playing.track != _playing?.track) return;
    _parked = (playing: parked.playing, position: position);
  }

  /// 試聽打斷的那一格（[QueueEntry.id]）；在試聽裡又換一首時還是原本那格。
  int? interrupted;

  /// 接著要試聽：記下被打斷的那一格。
  void willInterrupt() {
    if (temporary == null) interrupted = queue.current?.id;
  }

  // --- 收尾 ---

  /// 不管前面做了什麼：網路回來就接得下去，停著的按播放就播，關掉再開也接得上。
  void wrapUp() {
    run(second);
    outside
      ..networkUp = true
      ..slow = false;
    run(second * 5);
    if (wants) _until(() => !wants || status == PlaybackStatus.playing, 55);
    if (state != null && !wants) {
      outside
        ..dead.clear()
        ..blocked.clear()
        ..refusing.clear();
      pressPlay('最後按播放');
      _until(() => status == PlaybackStatus.playing, 25);
    }
    _expectPlaying('網路好了、按了播放');
    if (wants) {
      // 比連線逾時久：斷網時發出的都有結果了，不能影響正在播的。
      run(second * 18);
      _expectPlaying('播了一陣子');
      _expectPrepared();
    }
    _expectFinished();
    restart();
    if (state == null) return;
    outside
      ..dead.clear()
      ..blocked.clear()
      ..refusing.clear();
    pressPlay('重開後按播放');
    _until(() => status == PlaybackStatus.playing, 25);
    _expectPlaying('重開後按了播放');
    _expectFinished();
  }

  /// 等到 [done]，最多 [seconds] 秒。
  void _until(bool Function() done, int seconds) {
    for (var i = 0; i < seconds && !done(); i++) {
      run(second);
    }
  }

  void _expectPlaying(String when) {
    // 網址剛壞的，等它播完手上的、報出來。
    final ref = state?.track.ref;
    if (ref != null && outside.bad(ref)) {
      // 列表循環只有一首時要連三次才停，一次約 20 秒。
      _until(() => !wants || status == PlaybackStatus.playing, 90);
    }
    // 播不了而停住的（被擋、連三首、沒有下一首）在 [_onFailure] 就不算想播了；
    // 其他情況都要在播。
    if (!wants || status == PlaybackStatus.playing) return;
    violate(Rule.goesOn, '$when，${_name(_playing)} 在播', '一直是 ${status?.name}');
  }

  /// 接下來會播的那首；不知道（隨機循環的下一輪）或沒有是 null。
  Track? get _upNext {
    final current = queue.current;
    if (temporary case final t?) {
      if (t.next case final part?) return part.track;
      return current == null || t.stopsAt(current) ? null : current.track;
    }
    return queue.repeat == Repeat.one ? current?.track : queue.upcoming?.track;
  }

  void _expectPrepared() {
    final next = _upNext?.ref;
    if (status != PlaybackStatus.playing || next == null) return;
    // 剛換過歌的還在準備。
    _until(() => player.preparedRef == next, 20);
    if (outside.bad(next) || player.preparedRef == next) return;
    if (outside.everBlocked.contains(next.pluginId)) return;
    final asked = host.timedOut[next];
    violate(
      Rule.prepared,
      '${next.trackId} 已經準備好',
      '準備好的是 ${player.preparedRef?.trackId ?? '沒有'}',
      issue: asked == null
          ? null
          : asked.offline
          ? 56
          : 48,
    );
  }

  void _expectFinished() {
    // 斷網時問的那次要到連線逾時才結束。
    _until(() => _running.isEmpty, 20);
    if (_running.isEmpty) return;
    violate(
      Rule.finishes,
      '按過的都做完了',
      '還沒結束：${_running.join('、')}',
      issue: supersededLoadsHang ? 49 : null,
    );
    _running.clear();
  }

  static String describe(Queue queue, TemporaryPlay? temporary) => [
    [for (final e in queue.entries) '${e.id}:${e.track.title}'].join(' '),
    '目前 ${queue.current?.id}',
    queue.repeat.name,
    if (queue.originalOrder case final order?)
      '原順序 ${order.join(' ')}（${queue.resumeBefore}）',
    if (temporary != null)
      '試聽 ${[for (final t in temporary.group) t.title].join(' ')} '
          '第 ${temporary.index}（停在 ${temporary.stopEntryId}）',
  ].join('，');

  /// 關掉 App 再開：等排著的存檔（最多 2 秒，同 App 結束時），對過存下的才讀回。
  void restart() {
    final saver = _container.read(queueSaverProvider)!;
    // 等的時候又排了新的就接著等。
    var idle = false;
    for (var i = 0; i < 40 && !idle; i++) {
      unawaited(saver.idle.then((_) => idle = true));
      async.flushMicrotasks();
      if (!idle) {
        async.elapse(const Duration(milliseconds: 50));
        idle = false;
      }
    }
    // 最後一筆存檔失敗、之後什麼都沒變過：照約定等下一次才補，不算。
    final lost =
        // 2 秒內存不完就不等了（App 結束時的上限）。
        !idle ||
        store.failed != null &&
            (_changesAtWrite == _changes &&
                _liveAtWrite == describe(queue, temporary));
    final live = describe(queue, temporary);
    final s = state;
    SavedQueue? saved;
    try {
      saved = store.read();
    } on FormatException catch (e) {
      violate(Rule.saved, '讀得回來', '讀不回來：${e.message}');
    }
    if (!lost && (saved != null || queue.entries.isNotEmpty)) {
      final read = saved == null
          ? '沒有存'
          : describe(saved.queue, saved.temporary);
      if (read != live) {
        violate(Rule.saved, '存下 $live', '存的是 $read');
      } else if (_playing != null && s != null && saved != null) {
        final at = _known;
        final off = (saved.position - at).abs();
        final limit = s.status == PlaybackStatus.paused
            ? Duration.zero
            : second * 5;
        if (off > limit) {
          violate(
            Rule.saved,
            '存下 ${_name(_playing)} 的 ${_time(at)}（${s.status.name}）',
            '存的是 ${_time(saved.position)}',
            issue: _leftSameSong && !_positionKnown(s.status)
                ? placeOfSameSong
                : null,
          );
        }
      }
    }
    // 和 App 結束時一樣，先放掉播放器。
    store = FakeStore.reopen(store);
    unawaited(player.dispose());
    _container.dispose();
    async.flushMicrotasks();
    // 關掉時做到一半的不用做完。
    _running.clear();
    _seeking.clear();
    _seekingAfterLoad.clear();
    _draggedBack.clear();
    _odd.clear();
    _brokeAfterEnd = _pressedWhileSwitching = false;
    _leftTemporary = _leftSameSong = false;
    wants = false;
    _systemPaused = false;
    _waitingSince = null;
    _outOfBackgroundTime = false;
    _stoppedByBlock = null;
    _playerErrors.clear();
    _mayMoveOn = 0;
    _mayStartOver = false;
    _place = saved?.position ?? Duration.zero;
    _known = _place;
    _open(saved);
    _parked = switch (_playing) {
      final playing? => (playing: playing, position: saved!.position),
      null => null,
    };
    _stopEntry = temporary?.stopEntryId;
    run(Duration.zero);
    if (state case final s? when s.status != PlaybackStatus.paused) {
      violate(Rule.quiet, '重開後停著', '是 ${s.status.name}');
    }
  }

  /// 畫面上的播放鈕。
  void pressPlay(String name) {
    final s = state;
    if (s == null) return press(name, playback.playPause);
    if (s.playing) return press(name, playback.playPause, wants: false);
    press(
      name,
      playback.playPause,
      wants: true,
      place: s.status == PlaybackStatus.completed ? Duration.zero : null,
    );
  }

  void close() {
    // 和 App 結束時一樣，先放掉播放器。
    store = FakeStore.reopen(store);
    unawaited(player.dispose());
    _container.dispose();
    async.flushMicrotasks();
  }
}

String _time(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
