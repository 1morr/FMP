import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_saver.dart';

/// 佇列與它的動作。畫面只經這裡改佇列；要播哪首由佇列的目前那首決定，
/// 實際播放交給 [playbackProvider]。
final queueProvider = NotifierProvider<QueueController, Queue>(
  QueueController.new,
);

/// 打亂佇列用的亂數；測試換成固定種子的。
final queueRandomProvider = Provider<Random>((_) => Random());

/// 正在臨時播放的那首；不在臨時播放時是 null。只有 [QueueController] 改它，
/// 畫面只讀。
final temporaryPlayProvider =
    NotifierProvider<TemporaryPlayHolder, TemporaryPlay?>(
      TemporaryPlayHolder.new,
    );

/// [temporaryPlayProvider] 的持有者；只給 [QueueController] 用。
class TemporaryPlayHolder extends Notifier<TemporaryPlay?> {
  @override
  TemporaryPlay? build() => ref.read(savedQueueProvider)?.temporary;

  void set(TemporaryPlay? value) => state = value;
}

/// 臨時播放時用「＋」（[QueueController.toggleKept]）加進佇列的位置
/// （`QueueEntry.id`，不重複使用），再按一次才知道要拿掉哪一筆（決定 0178）。存起來，
/// 重開 App 後照樣拿得掉。只有 [QueueController] 改它。
final keptEntriesProvider = NotifierProvider<KeptEntries, Set<int>>(
  KeptEntries.new,
);

/// [keptEntriesProvider] 的持有者；只給 [QueueController] 用。
class KeptEntries extends SavedSetting<Set<int>> {
  @override
  String get key => 'queue.keptEntries';

  @override
  Set<int> get fallback => const {};

  @override
  String encode(Set<int> value) => value.join(',');

  @override
  ({Set<int> value})? decode(String raw) {
    final ids = <int>{};
    for (final part in raw.split(',').where((part) => part.isNotEmpty)) {
      final id = int.tryParse(part);
      if (id == null) return null;
      ids.add(id);
    }
    return (value: ids);
  }
}

/// 臨時播放的這首在還沒播的裡面有沒有（`queued`），以及其中有沒有「＋」加的、
/// 再按一次可以拿掉的（`kept`）。
final keepingProvider = Provider.family<({bool queued, bool kept}), TrackRef>((
  ref,
  track,
) {
  final queue = ref.watch(queueProvider);
  return (
    queued: _waiting(queue, track).isNotEmpty,
    kept: _keptEntry(queue, track, ref.watch(keptEntriesProvider)) != null,
  );
});

/// [track] 還沒播的位置。臨時播放時目前那首也還沒播，算在裡面。
Iterable<QueueEntry> _waiting(Queue queue, TrackRef track) => queue.entries
    .skip(queue.currentIndex ?? 0)
    .where((entry) => entry.track.ref == track);

QueueEntry? _keptEntry(Queue queue, TrackRef track, Set<int> kept) =>
    _waiting(queue, track).where((entry) => kept.contains(entry.id)).lastOrNull;

/// 佇列現在是哪一份（一張歌單、一張榜）的歌。
class QueueSource {
  const QueueSource(this.id, this.entries);

  /// 那一份的身分，由要播它的人定，例如 `RemotePlaylistRef`。
  final Object id;

  /// 佇列裡屬於它的位置（`QueueEntry.id`）。
  final Set<int> entries;
}

/// 沒有整份播過、或清空了是 null；重開 App 也是 null。只有 [QueueController] 改它。
final queueSourceProvider = NotifierProvider<QueueSourceHolder, QueueSource?>(
  QueueSourceHolder.new,
);

/// [queueSourceProvider] 的持有者；只給 [QueueController] 用。
class QueueSourceHolder extends Notifier<QueueSource?> {
  @override
  QueueSource? build() => null;

  void set(QueueSource? value) => state = value;
}

/// 使用者按了播、第一批歌還沒讀到的那一份（`QueueSource.id`）；沒有是 null。只有
/// [QueueController] 改它。
final startingSourceProvider = NotifierProvider<StartingSourceHolder, Object?>(
  StartingSourceHolder.new,
);

/// [startingSourceProvider] 的持有者；只給 [QueueController] 用。
class StartingSourceHolder extends Notifier<Object?> {
  @override
  Object? build() => null;

  void set(Object? value) => state = value;
}

/// 正在播的是哪一份：佇列目前那首屬於它，而且不在臨時播放。都不是時是 null。
final playingSourceProvider = Provider<Object?>((ref) {
  final source = ref.watch(queueSourceProvider);
  if (source == null || ref.watch(temporaryPlayProvider) != null) return null;
  final current = ref.watch(queueProvider.select((q) => q.current?.id));
  return source.entries.contains(current) ? source.id : null;
});

/// 一次「整份播」：先 [start] 播第一批，之後讀到的用 [add] 接在後面，讀完或讀不到
/// 就 [finish]。使用者做了別的事（清空佇列、另一份開始播；還沒開始時按了別的歌、
/// 暫停、繼續或另一份）之後就失效（[live]），再叫什麼都不做，所以晚到的歌不會插錯，也不會
/// 讓停掉的又響起來。離開頁面不影響它。
class QueueFill {
  QueueFill._(this._queue, this.id);

  final QueueController _queue;
  final Object id;

  bool _started = false;

  bool get live => _queue._isLive(this);

  /// 佇列換成 [tracks] 並開始播：從第一首；[shuffle] 時隨機挑一首開始、其餘打亂。
  /// 已經失效或沒有歌就不播，回 false。
  bool start(List<Track> tracks, {bool shuffle = false}) {
    if (!live || _started || tracks.isEmpty) return false;
    _started = true;
    _queue._startFill(this, tracks, shuffle: shuffle);
    return true;
  }

  /// 接著讀到的，排在這一份的最後一首後面。[last] 時排在整個佇列最後：一直會再補的
  /// （隨心聽），才不會把使用者自己加的歌一直往後推。
  ///
  /// [keepPlayed] 是走過的只留最近幾首，佇列才不會一直長：更早的裡面，這一份放的
  /// 同時拿掉，使用者自己加的留著；null 是都留著。
  void add(List<Track> tracks, {bool last = false, int? keepPlayed}) {
    if (live && _started && tracks.isNotEmpty) {
      _queue._addToFill(tracks, last: last, keepPlayed: keepPlayed);
    }
  }

  /// 不會再有了。
  void finish() {
    if (live) _queue._finishFill(this);
  }
}

/// 連續幾首播不了就停止（brief〈播放〉）。
const maxConsecutiveFailures = 3;

/// 一首播不了之後佇列怎麼處理。
enum FailureOutcome {
  /// 跳到下一首。
  skipped,

  /// 臨時播放的曲目播不了，回到佇列原本那首。
  returnedToQueue,

  /// 整份播讀到的最後一首，後面還在讀：先停在這首，讀到就跳過去。
  waitingForMore,

  /// 連續 [maxConsecutiveFailures] 首播不了，停在這首。
  stopped,

  /// 停在這首：沒有下一首可跳，或音源要求驗證、整個播不了（brief〈錯誤、log 與
  /// 診斷〉：跳下一首也一樣）。
  stayed,
}

/// 最近一次播放失敗與佇列的處理；畫面依它提示（Toast）。
class PlaybackFailure {
  const PlaybackFailure(this.state, this.outcome, {required this.streak});

  /// 失敗的那首與原因（[PlaybackState.error]）。
  final PlaybackState state;
  final FailureOutcome outcome;

  /// 連續第幾首播不了，含這一首。
  final int streak;

  @override
  String toString() => 'PlaybackFailure($state, ${outcome.name}, $streak)';
}

/// 最近一次播放失敗；還沒失敗過是 null。只有 [QueueController] 改它，畫面
/// 聽它出提示。
final playbackFailureProvider =
    NotifierProvider<PlaybackFailureHolder, PlaybackFailure?>(
      PlaybackFailureHolder.new,
    );

/// [playbackFailureProvider] 的持有者；只給 [QueueController] 用。
class PlaybackFailureHolder extends Notifier<PlaybackFailure?> {
  @override
  PlaybackFailure? build() => null;

  void set(PlaybackFailure value) => state = value;
}

/// 上一首、下一首鈕能不能按。臨時播放時是在組內移動，走出組的兩端就回到
/// 佇列，所以組內還有、或佇列有目前那首（回得去）就能按。
final skipAvailableProvider = Provider<({bool previous, bool next})>((ref) {
  final queue = ref.watch(queueProvider);
  if (ref.watch(temporaryPlayProvider) case final temporary?) {
    final back = queue.current != null;
    return (
      previous: back || temporary.previous != null,
      next: back || temporary.next != null,
    );
  }
  return (previous: queue.hasPrevious, next: queue.hasNext);
});

/// 把佇列（[Queue]）接上播放：目前那首換了就播它，播完自動接下一首（單曲
/// 循環時重播同一首），清空或移除後沒有可播的就停止（brief〈播放〉）。
/// 開關隨機、換循環都不打斷正在播的那首。
///
/// 臨時播放（[temporaryPlayProvider]）時佇列的目前那首是「接下來」的第一首
/// （決定 0154）：播完或按上一首、下一首就回到它，從頭播；臨時播放一組分 P
/// 時，播完、上一首、下一首先在組內移動，整組播完或走出兩端才回去。臨時播放時
/// 改佇列（加入、拖動、移除）都不打斷正在播的臨時曲目。
///
/// 沒有網路時在原地等（[PlaybackStatus.waitingForNetwork]）不是播不了，佇列不動。
///
/// 一首播不了（[Playback] 已重新解析過一次）就跳下一首，臨時曲目回到佇列；
/// 連續 [maxConsecutiveFailures] 首播不了、沒有下一首、或音源要求驗證、
/// 整個播不了時停在那首；整份播的後面還在讀時算有下一首，等讀到。處理結果放
/// [playbackFailureProvider]。
///
/// 下一首會播哪首（[_upcoming]）一變就告訴 [Playback.preloadNext]，由它預載。
class QueueController extends Notifier<Queue> {
  /// 連續幾首播不了；有一首開始播就歸零。
  int _failures = 0;

  /// 正在接後面幾頁的整份播。
  QueueFill? _fill;

  /// 按了播、還沒開始的；真的開始才取代 [_fill]，讀不到時原本那份照樣接完。
  QueueFill? _starting;

  /// 讀到的最後一首播完或播不了，後面還在讀：讀到就接著播。
  bool _awaitingMore = false;

  @override
  Queue build() {
    ref.listen(playbackProvider, (previous, next) {
      // 等第一批歌的時候使用者按了暫停或繼續：不要再換成那一份。
      if ((previous?.status == PlaybackStatus.paused) !=
          (next?.status == PlaybackStatus.paused)) {
        _cancelStarting();
      }
      if (next?.status == PlaybackStatus.completed &&
          previous?.status != PlaybackStatus.completed) {
        unawaited(_onCompleted());
      }
      if (next?.status == PlaybackStatus.playing) {
        _failures = 0;
        // 重啟後還原的佇列沒有改過，第一次出聲時才告訴播放層下一首。
        if (previous?.status != PlaybackStatus.playing) _preloadUpcoming();
      }
      if (next != null &&
          next.status == PlaybackStatus.failed &&
          previous?.status != PlaybackStatus.failed) {
        _onFailed(next);
      }
      final saver = ref.read(queueSaverProvider);
      if (saver == null) return;
      if (_positionToSave() case final position?) {
        saver.positionChanged(
          position,
          now:
              previous?.track != next?.track ||
              previous?.status != next?.status ||
              _jumped(previous, next),
        );
      }
    });
    // 臨時播放開始、換分 P 或結束：正在播的換了。
    ref.listen(temporaryPlayProvider, (_, temporary) {
      ref
          .read(queueSaverProvider)
          ?.changed(state, temporary, _positionToSave());
      _preloadUpcoming();
    });
    listenSelf((_, queue) {
      ref
          .read(queueSaverProvider)
          ?.changed(queue, _temporary, _positionToSave());
      _preloadUpcoming();
    });
    return ref.read(savedQueueProvider)?.queue ?? Queue.empty;
  }

  /// 重啟後要回到的位置（決定 0154）：正在播的那首（臨時播放的，否則佇列的
  /// 目前那首）正在播、暫停或還原時的位置；播完、停止時從頭。還不知道時是
  /// null，沿用上次存的：解析、載入中、失敗，以及播放還停在別的（剛結束臨時
  /// 播放、剛換曲還沒開始播）時；換曲時從頭由 [QueueSaver.changed] 處理。
  Duration? _positionToSave() {
    final item = _item;
    if (item == null) return Duration.zero;
    final playback = ref.read(playbackProvider);
    if (playback == null) return Duration.zero;
    if (_playback.item != item) return null;
    return switch (playback.status) {
      PlaybackStatus.resolving ||
      PlaybackStatus.loading ||
      PlaybackStatus.failed => null,
      PlaybackStatus.completed => Duration.zero,
      PlaybackStatus.buffering ||
      PlaybackStatus.waitingForNetwork ||
      PlaybackStatus.playing ||
      PlaybackStatus.paused => playback.position,
    };
  }

  Playback get _playback => ref.read(playbackProvider.notifier);

  /// 告訴播放層下一首會播哪首（[_upcoming]），讓它預載。
  void _preloadUpcoming() => _playback.preloadNext(_upcoming());

  /// 接下來會播的曲目：臨時播放時是組內的下一個，已是最後一個就是要回去的
  /// 佇列目前那首（回去會停住時沒有，[TemporaryPlay.stopsAt]）；單曲循環時是
  /// 同一首（自然播完時重播），否則是佇列的下一首（[Queue.upcoming]）。
  Track? _upcoming() {
    final current = state.current;
    final temporary = _temporary;
    if (temporary?.next case final part?) return part.track;
    if (current == null) return null;
    if (temporary != null) {
      return temporary.stopsAt(current) ? null : current.track;
    }
    if (state.repeat == Repeat.one) return current.track;
    return state.upcoming?.track;
  }

  Random get _random => ref.read(queueRandomProvider);

  TemporaryPlay? get _temporary => ref.read(temporaryPlayProvider);

  /// 正在播、或接著要播的是哪一個；改完佇列與 [_temporary] 才讀。
  Object? get _item => playingItem(state, _temporary);

  set _temporary(TemporaryPlay? value) =>
      ref.read(temporaryPlayProvider.notifier).set(value);

  /// 開關隨機。
  void toggleShuffle() =>
      state = state.shuffled ? state.unshuffle() : state.shuffle(_random);

  /// 循環依序切到下一個：不循環 → 列表 → 單曲 → 不循環。
  void cycleRepeat() => state = state.withRepeat(state.repeat.cycled);

  /// 使用者要播 [id] 這一份：先標成要播，歌讀到了再 [QueueFill.start]。正在播的、
  /// 正在接的先不動。
  QueueFill playSource(Object id) {
    final fill = QueueFill._(this, id);
    _setStarting(fill);
    return fill;
  }

  /// 重開 App 後接回上次的 [id]：佇列裡 [entries] 那些位置是它放的，之後可以再
  /// [QueueFill.add]。一個都不在了，或已經有別的一份，就是一般的佇列，回 null。
  QueueFill? resumeSource(Object id, Set<int> entries) {
    final ids = {
      for (final entry in state.entries)
        if (entries.contains(entry.id)) entry.id,
    };
    if (ids.isEmpty || _source != null || _starting != null) return null;
    _setSource(QueueSource(id, ids));
    return _fill = QueueFill._(this, id).._started = true;
  }

  bool _isLive(QueueFill fill) =>
      ref.mounted && (_fill == fill || _starting == fill);

  void _setStarting(QueueFill? fill) {
    _starting = fill;
    ref.read(startingSourceProvider.notifier).set(fill?.id);
  }

  QueueSource? get _source => ref.read(queueSourceProvider);

  void _setSource(QueueSource? source) =>
      ref.read(queueSourceProvider.notifier).set(source);

  void _startFill(QueueFill fill, List<Track> tracks, {required bool shuffle}) {
    _failures = 0;
    _setStarting(null);
    _fill = fill;
    _awaitingMore = false;
    _temporary = null;
    var queue = state.replacedWith(tracks);
    final ids = {for (final entry in queue.entries) entry.id};
    if (shuffle) {
      queue = queue.jumpTo(_random.nextInt(tracks.length)).shuffle(_random);
    }
    state = queue;
    _setSource(QueueSource(fill.id, ids));
    unawaited(_playback.playFromStart(queue.current!.track, item: _item));
  }

  void _addToFill(
    List<Track> tracks, {
    required bool last,
    required int? keepPlayed,
  }) {
    final source = _source!;
    final before = state.nextEntryId;
    var queue = state.fill(
      tracks,
      siblings: last
          ? {for (final entry in state.entries) entry.id}
          : source.entries,
      random: _random,
    );
    final ids = {
      ...source.entries,
      for (var id = before; id < queue.nextEntryId; id++) id,
    };
    if (keepPlayed != null) {
      // 都在目前那首前面，拿掉不會換掉它。
      for (var i = queue.currentIndex! - keepPlayed - 1; i >= 0; i--) {
        if (ids.contains(queue.entries[i].id)) queue = queue.remove(i);
      }
      ids.retainAll({for (final entry in queue.entries) entry.id});
    }
    _setSource(QueueSource(source.id, ids));
    state = queue;
    _continueAwaited();
  }

  void _finishFill(QueueFill fill) {
    if (_starting == fill) return _setStarting(null);
    _fill = null;
    _continueAwaited();
  }

  /// 目前那首是這一份讀到的最後一首，後面還在讀。
  bool get _moreToCome =>
      _fill != null && state.currentIndex == state.entries.length - 1;

  /// 播完（或播不了）在等後面的歌，而且使用者沒有再動過：接著播。
  void _continueAwaited() {
    if (!_awaitingMore) return;
    _awaitingMore = false;
    final playback = ref.read(playbackProvider);
    if ((playback?.status == PlaybackStatus.completed ||
            playback?.status == PlaybackStatus.failed) &&
        playback?.track == state.current?.track &&
        _temporary == null) {
      unawaited(_advance());
    }
  }

  /// 還在等第一批歌的整份播不算數了。
  void _cancelStarting() {
    if (_starting != null) _setStarting(null);
  }

  void _cancelFill() {
    _cancelStarting();
    _fill = null;
    _awaitingMore = false;
    _setSource(null);
  }

  /// 加入佇列：排在最後。佇列是空的就開始播加入的第一首；有目前那首時
  /// （播放中、暫停、播完、重啟後還原）不換、不自動播。
  Future<void> add(List<Track> tracks) => _insert((queue) => queue.add(tracks));

  /// 下一首播放：插在目前那首後面（臨時播放中是「接下來」的最前面）；沒有
  /// 目前那首時排在最後並開始播。
  Future<void> playNext(List<Track> tracks) => _insert(
    (queue) => queue.playNext(tracks, currentIsUpNext: _temporary != null),
  );

  /// 臨時播放 [track]：在佇列之外播它，佇列不動。
  Future<void> playTemporarily(Track track) => playGroupTemporarily([track]);

  /// 把一組分 P [group] 整組當成一首臨時播放，從第 [start] 個開始：組內播完
  /// 一個接下一個，上一首、下一首在組內移動，整組播完才回佇列。其餘同
  /// [playTemporarily]。
  Future<void> playGroupTemporarily(List<Track> group, {int start = 0}) {
    _failures = 0;
    _cancelStarting();
    final temporary = TemporaryPlay.start(
      group,
      start: start,
      previous: _temporary,
    );
    _temporary = temporary;
    return _playback.playFromStart(temporary.track, item: _item);
  }

  /// 臨時播放換到組內的 [part]（上一個或下一個分 P）。
  Future<void> _playPart(TemporaryPlay part) {
    _temporary = part;
    return _playback.playFromStart(part.track, item: _item);
  }

  /// 臨時播放走完了（播完、播不了、按上一首或下一首）：回到佇列，目前那首從頭
  /// 播。該停住時（[TemporaryPlay.stopsAt]）停在它的開頭。佇列沒有目前那首時
  /// 回不去，照舊臨時播放。
  Future<void> _backToQueue() async {
    final temporary = _temporary;
    final entry = state.current;
    if (temporary == null || entry == null) return;
    _temporary = null;
    await (temporary.stopsAt(entry)
        ? _playback.stopAt(entry.track, item: _item)
        : _playback.playFromStart(entry.track, item: _item));
  }

  /// 從 [index] 那首開始播；臨時播放就結束。
  Future<void> playAt(int index) {
    _failures = 0;
    _cancelStarting();
    final interrupted = _temporary != null;
    _temporary = null;
    state = state.jumpTo(index);
    return interrupted
        ? _playback.playFromStart(state.current!.track, item: _item)
        : _playCurrent();
  }

  /// 下一首；沒有下一首時什麼都不做。臨時播放時是回到佇列。使用者自己
  /// 按的，連續失敗重新算。
  Future<void> next() {
    _failures = 0;
    _cancelStarting();
    return _advance();
  }

  /// 往下一首走（播完、播不了跳過、按下一首）。臨時播放時先走組內的下一
  /// 個，沒有了才回佇列。
  Future<void> _advance() async {
    if (_temporary case final temporary?) {
      if (temporary.next case final part?) return _playPart(part);
      return _backToQueue();
    }
    if (state.next(_random) case final queue?) {
      state = queue;
      await _playCurrent();
    }
  }

  /// 上一首；沒有上一首時什麼都不做。臨時播放時是組內的上一個，已是第一個
  /// 就回到佇列。
  Future<void> previous() async {
    _failures = 0;
    _cancelStarting();
    if (_temporary case final temporary?) {
      if (temporary.previous case final part?) return _playPart(part);
      return _backToQueue();
    }
    if (state.previous() case final queue?) {
      state = queue;
      await _playCurrent();
    }
  }

  /// 拖動排序，不打斷播放。
  void move(int from, int to) =>
      state = state.move(from, to, currentIsUpNext: _temporary != null);

  /// 把 [index] 那首移到下一個要播的位置，不打斷播放。
  void moveToNext(int index) =>
      state = state.moveToNext(index, currentIsUpNext: _temporary != null);

  /// 移除 [index] 那首。移除的是正在播的那首時接著播下一首；它停著（暫停、播完、
  /// 播不了）時換到下一首的開頭、照舊停著（決定 0151）；後面沒有歌時停在
  /// 前一首的開頭（[Queue.stepsBackOnRemove]），整個空了就停止。臨時播放時不動
  /// 播放，回去的地方變成換上來的目前那首。
  Future<void> remove(int index) async {
    final wasCurrent = index == state.currentIndex;
    // 等網路的也算想播。
    final wantedToPlay = ref.read(playbackProvider)?.playing ?? false;
    final stepsBack = state.stepsBackOnRemove(index);
    final temporary = _temporary;
    if (temporary != null && stepsBack) {
      // 先記下來再改佇列：佇列一變就會問下一首要不要預載。
      _temporary = temporary.stoppingAt(state.entries[index - 1]);
    }
    state = state.remove(index, _random);
    if (state.isEmpty) _cancelFill();
    if (!wasCurrent || temporary != null) return;
    if (state.current case final entry?) {
      await (stepsBack || !wantedToPlay
          ? _playback.stopAt(entry.track, item: _item)
          : _playCurrent());
    } else {
      await _playback.stop();
    }
  }

  /// 移除 [QueueEntry.id] 是 [id] 的那首；已經不在了就什麼都不做。
  Future<void> removeEntry(int id) async {
    final index = state.entries.indexWhere((entry) => entry.id == id);
    if (index >= 0) await remove(index);
  }

  /// 臨時播放的 [track] 要不要留下來：排到佇列最後；已經用這裡加過就拿掉那一筆。
  /// 佇列原本就有的同一首不動。都不打斷正在播的。臨時播放已經結束（按得慢了）時
  /// 什麼都不做：那一筆可能正在播。
  Future<void> toggleKept(Track track) async {
    if (_temporary == null) return;
    final kept = ref.read(keptEntriesProvider);
    if (_keptEntry(state, track.ref, kept) case final entry?) {
      return removeEntry(entry.id);
    }
    if (_waiting(state, track.ref).isNotEmpty) return;
    final id = state.nextEntryId;
    final added = add([track]);
    // 已經不在佇列裡的順便忘掉。
    await ref.read(keptEntriesProvider.notifier).set({
      for (final entry in state.entries)
        if (entry.id == id || kept.contains(entry.id)) entry.id,
    });
    await added;
  }

  /// 清空佇列並停止播放，臨時播放也一起停。
  Future<void> clear() async {
    _cancelFill();
    _temporary = null;
    state = state.clear();
    await _playback.stop();
  }

  /// 重啟後佇列與目前那首還在、不自動播（brief〈播放〉）時，加一首不能讓
  /// 佇列跳離原本那首，所以看有沒有目前那首，不看有沒有在播。臨時播放時
  /// 不打斷它，加入的成為回去的地方。
  Future<void> _insert(Queue Function(Queue) insert) async {
    final hadCurrent = state.current != null;
    if (!hadCurrent) _cancelStarting();
    state = insert(state);
    if (!hadCurrent && _temporary == null) await _playCurrent();
  }

  /// 臨時播放的那首播完或播不了：回到佇列；佇列沒有目前那首（回不去）就
  /// 結束臨時播放，停在那首，之後加入佇列照常開始播。
  Future<void> _endTemporary() async {
    if (state.current == null) {
      _temporary = null;
      return;
    }
    await _backToQueue();
  }

  /// [failed] 播不了：決定跳下一首、回佇列或停下，記進
  /// [playbackFailureProvider]，再去做。等這一輪通知送完再動播放，其他聽眾
  /// 才收得到這次失敗。
  void _onFailed(PlaybackState failed) {
    final streak = ++_failures;
    final temporary = _temporary != null;
    final FailureOutcome outcome;
    if (failed.error is VerificationRequired || failed.error is SourceBlocked) {
      outcome = FailureOutcome.stayed;
    } else if (streak >= maxConsecutiveFailures) {
      outcome = FailureOutcome.stopped;
    } else if (temporary &&
        failed.track == _temporary!.track &&
        _temporary!.next != null) {
      // 一組分 P 裡正在播的那個播不了：跳到組內的下一個。
      outcome = FailureOutcome.skipped;
    } else if (temporary) {
      outcome = state.current == null
          ? FailureOutcome.stayed
          : FailureOutcome.returnedToQueue;
    } else if (failed.track == state.current?.track && _moreToCome) {
      outcome = FailureOutcome.waitingForMore;
    } else if (failed.track == state.current?.track && state.hasNext) {
      outcome = FailureOutcome.skipped;
    } else {
      outcome = FailureOutcome.stayed;
    }
    if (outcome == FailureOutcome.stopped || outcome == FailureOutcome.stayed) {
      _failures = 0;
    }
    ref
        .read(playbackFailureProvider.notifier)
        .set(PlaybackFailure(failed, outcome, streak: streak));
    switch (outcome) {
      case FailureOutcome.waitingForMore:
        _awaitingMore = true;
      case FailureOutcome.skipped:
        unawaited(Future.microtask(_advance));
      case FailureOutcome.returnedToQueue:
        unawaited(Future.microtask(_endTemporary));
      case FailureOutcome.stopped || FailureOutcome.stayed:
        // 停在這首；臨時曲目停下時就不回佇列了。
        if (temporary && state.current == null) _temporary = null;
    }
  }

  /// 一首自然播完：臨時播放的接組內的下一個，整組播完才回到佇列（單曲循環
  /// 也一樣）；單曲循環重播它，否則接下一首。
  Future<void> _onCompleted() {
    if (_temporary case final temporary?) {
      if (temporary.next case final part?) return _playPart(part);
      return _endTemporary();
    }
    if (state.repeat == Repeat.one) return _playCurrent();
    if (_moreToCome) {
      _awaitingMore = true;
      return Future.value();
    }
    return _advance();
  }

  static bool _jumped(PlaybackState? previous, PlaybackState? next) =>
      previous != null &&
      next != null &&
      positionJumped(previous.position, next.position);

  Future<void> _playCurrent() async {
    if (state.current case final entry?) {
      await _playback.play(entry.track, item: _item);
    }
  }
}
