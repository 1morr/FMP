import 'dart:math';

import 'package:fmp/domain/track.dart';

/// 循環（brief〈播放〉）：不循環、列表循環、單曲循環。
enum Repeat {
  off,
  all,
  one;

  /// 切換鈕依序切到的下一個：不循環 → 列表 → 單曲 → 不循環。
  Repeat get cycled => values[(index + 1) % values.length];
}

/// 佇列裡的一個位置。同一首曲目可以排好幾次，靠 [id] 分開；[id] 在同一個
/// 佇列裡不重複，畫面拿它當列的鍵。
class QueueEntry {
  const QueueEntry(this.id, this.track);

  final int id;
  final Track track;

  @override
  bool operator ==(Object other) =>
      other is QueueEntry && other.id == id && other.track == track;

  @override
  int get hashCode => Object.hash(id, track);

  @override
  String toString() => 'QueueEntry($id, ${track.ref.logId})';
}

/// 佇列（`GLOSSARY.md`）：要播放的曲目序列，含播過的與接下來的，
/// [entries] 永遠是播放順序。不可變：每個動作回傳新的佇列。
///
/// 目前那首（[currentIndex]）以前是播過的，以後是接下來的。臨時播放時它還沒
/// 播，是「接下來」的第一首：拖動不改 [currentIndex]，換的是那一格裡的歌
/// （`currentIsUpNext`）。只有空佇列沒有
/// 目前那首：移除目前那首、而它後面沒有歌時，退到前一首（[stepsBackOnRemove]）。
/// 那一首已經播過了，所以由 `playback/` 停在它的開頭、不出聲；之後加歌只排到
/// 後面，臨時播放完回到它時也停著，使用者自己按播放或點它才響。
///
/// 播放模式（隨機與循環）也在這裡：隨機時 [entries] 是打亂後的播放順序，
/// 原順序另外留著，關掉隨機時恢復。播放由 `playback/` 依目前那首去做。
class Queue {
  const Queue._(
    this.entries,
    this.currentIndex,
    this._nextId, {
    this.repeat = Repeat.off,
    this._original,
    this._pinned = const {},
    this._resume,
  });

  /// [_resume] 是原順序的最後面。
  static const _atEnd = -1;

  static const empty = Queue._([], null, 0);

  /// 從保存的狀態還原（`data/` 讀回時用）：[entries] 是播放順序，
  /// [originalOrder] 是隨機時的原順序，其餘的位置算拖動過或插進來的；
  /// 不隨機時是 null。[resumeBefore] 是 [Queue.resumeBefore]，認不得的當作
  /// 沒有。[currentEntryId] 是 null 而佇列不空時（舊版移除正在播的
  /// 最後一首之後存的）停在最後一首。對不起來（id 重複、目前那首或原順序裡有不存在的
  /// 位置、[nextEntryId] 不比每個 id 大）就丟 [FormatException]。
  factory Queue.restore({
    required List<QueueEntry> entries,
    required int? currentEntryId,
    required int nextEntryId,
    required Repeat repeat,
    required List<int>? originalOrder,
    int? resumeBefore,
  }) {
    final ids = [for (final entry in entries) entry.id];
    final idSet = ids.toSet();
    if (idSet.length != ids.length) {
      throw const FormatException('Duplicate queue entry ids');
    }
    if (ids.any((id) => id >= nextEntryId)) {
      throw const FormatException('A queue entry id is not below the next id');
    }
    final currentIndex = currentEntryId == null
        ? (ids.isEmpty ? null : ids.length - 1)
        : ids.indexOf(currentEntryId);
    if (currentIndex == -1) {
      throw const FormatException('The current queue entry is missing');
    }
    final original = originalOrder;
    if (original != null &&
        (original.toSet().length != original.length ||
            !idSet.containsAll(original))) {
      throw const FormatException('The original order does not match');
    }
    return Queue._(
      List.unmodifiable(entries),
      currentIndex,
      nextEntryId,
      repeat: repeat,
      original: original == null ? null : List.unmodifiable(original),
      pinned: original == null ? const {} : idSet.difference(original.toSet()),
      resume:
          original != null &&
              (resumeBefore == _atEnd || original.contains(resumeBefore))
          ? resumeBefore
          : null,
    );
  }

  /// 播放順序，不能從外面改。
  final List<QueueEntry> entries;

  /// 目前那首在 [entries] 的位置；佇列是空的時是 null。
  final int? currentIndex;

  /// 下一個加入的位置用的 [QueueEntry.id]。
  final int _nextId;

  /// 隨機時的原順序（[QueueEntry.id]），不含 [_pinned] 的；不隨機時是 null。
  final List<int>? _original;

  /// 隨機時拖動過或用「下一首播放」插進來的位置：關掉隨機後排在正在播的
  /// 那首後面，不回原位。
  final Set<int> _pinned;

  /// 臨時播放中把歌排到目前那首（還沒播）前面時，原順序裡接著要播的那一首
  /// （[QueueEntry.id]，或 [_atEnd]）：關掉隨機時，排到前面的那幾首放在它前面，
  /// 不然從原順序找不到它們的位置。沒有是 null。
  final int? _resume;

  /// 循環。單曲循環只管一首自然播完後重播（由 `playback/` 做），手動的
  /// 上一首、下一首照不循環走。
  final Repeat repeat;

  /// 隨機開著。
  bool get shuffled => _original != null;

  /// 下一個加入的位置用的 [QueueEntry.id]；保存用，還原時交回 [Queue.restore]。
  int get nextEntryId => _nextId;

  /// 隨機時的原順序（[QueueEntry.id]），不含拖動過、用「下一首播放」插進來
  /// 的位置；不隨機時是 null。保存用，還原時交回 [Queue.restore]。
  List<int>? get originalOrder => _original;

  /// 保存用，還原時交回 [Queue.restore]。
  int? get resumeBefore => _resume;

  bool get isEmpty => entries.isEmpty;

  QueueEntry? get current => switch (currentIndex) {
    final index? => entries[index],
    null => null,
  };

  /// 有下一首可以切：還沒到最後一首，或列表循環會繞回去。
  bool get hasNext => switch (currentIndex) {
    final index? => index < entries.length - 1 || repeat == Repeat.all,
    null => false,
  };

  /// 有上一首可以切：不在第一首，或列表循環會繞到最後一首。
  bool get hasPrevious => switch (currentIndex) {
    final index? => index > 0 || repeat == Repeat.all,
    null => false,
  };

  /// 加入佇列：排在最後。沒有目前那首時，加入的第一首成為目前那首。隨機時
  /// 也排在播放順序最後，原順序裡同樣在最後。
  Queue add(List<Track> tracks) => _insert(entries.length, tracks, pin: false);

  /// 整份換成 [tracks]，從第一首起；循環照舊，隨機關掉。
  Queue replacedWith(List<Track> tracks) => Queue._(
    List.unmodifiable([
      for (final (i, track) in tracks.indexed) QueueEntry(_nextId + i, track),
    ]),
    tracks.isEmpty ? null : 0,
    _nextId + tracks.length,
    repeat: repeat,
  );

  /// 整份播的後面幾頁讀到了：接在同一份（[siblings]，[QueueEntry.id]）的最後一首
  /// 後面，使用者另外加到佇列最後的留在它們後面。目前那首不變，新的都還沒播。
  ///
  /// 隨機時每一首各自插進還沒播的隨機位置，全部讀完就等於整份一起打亂；使用者用
  /// 「下一首播放」排在最前面的不被隔開。
  Queue fill(List<Track> tracks, {required Set<int> siblings, Random? random}) {
    final current = currentIndex;
    if (tracks.isEmpty || current == null) return this;
    final added = [
      for (final (i, track) in tracks.indexed) QueueEntry(_nextId + i, track),
    ];
    final filled = [...entries];
    final original = _original;
    if (original == null) {
      final last = entries.lastIndexWhere((e) => siblings.contains(e.id));
      filled.insertAll(max(last, current) + 1, added);
      return _with(
        List.unmodifiable(filled),
        current,
        nextId: _nextId + added.length,
      );
    }
    var from = current + 1;
    while (from < entries.length && _pinned.contains(entries[from].id)) {
      from++;
    }
    final dice = random ?? Random();
    for (final entry in added) {
      filled.insert(from + dice.nextInt(filled.length - from + 1), entry);
    }
    final last = original.lastIndexWhere(siblings.contains);
    final at = last < 0 ? original.length : last + 1;
    return _with(
      List.unmodifiable(filled),
      current,
      nextId: _nextId + added.length,
      original: List.unmodifiable(
        [...original]..insertAll(at, added.map((e) => e.id)),
      ),
      resume: _resume == _atEnd && at == original.length
          ? added.first.id
          : _resume,
    );
  }

  /// 下一首播放：依序插在目前那首後面。沒有目前那首時排在最後，插入的
  /// 第一首成為目前那首。隨機時一樣是下一首，關掉隨機後排在正在播的那首
  /// 後面。
  /// [currentIsUpNext]（臨時播放中）時目前那首還沒播：插在它前面，插入的第一
  /// 首成為目前那首。
  Queue playNext(List<Track> tracks, {bool currentIsUpNext = false}) {
    final current = currentIndex;
    if (current == null) return _insert(entries.length, tracks, pin: true);
    if (!currentIsUpNext) return _insert(current + 1, tracks, pin: true);
    final queue = _insert(current, tracks, pin: true);
    return queue.jumpTo(current)._placedBefore(this);
  }

  /// 下一首；沒有下一首時是 null。列表循環時最後一首的下一首是第一首；
  /// 隨機加列表循環時整串重新打亂（用 [random]）再播一輪。
  Queue? next([Random? random]) {
    if (!hasNext) return null;
    final index = currentIndex!;
    if (index < entries.length - 1) return jumpTo(index + 1);
    return shuffled ? _reshuffled(random) : jumpTo(0);
  }

  /// [next] 會到的那個位置，給預載用；沒有下一首，或隨機加列表循環在最後
  /// 一首（下一輪要重新打亂，還不知道是哪首）時是 null。
  QueueEntry? get upcoming {
    if (!hasNext) return null;
    final index = currentIndex!;
    if (index < entries.length - 1) return entries[index + 1];
    return shuffled ? null : entries.first;
  }

  /// 上一首；沒有上一首時是 null。列表循環時第一首的上一首是最後一首。
  Queue? previous() {
    if (!hasPrevious) return null;
    final index = currentIndex!;
    return jumpTo(index > 0 ? index - 1 : entries.length - 1);
  }

  /// 換循環。
  Queue withRepeat(Repeat mode) => Queue._(
    entries,
    currentIndex,
    _nextId,
    repeat: mode,
    original: _original,
    pinned: _pinned,
    resume: _resume,
  );

  /// 讓 [index] 那個位置成為目前那首。
  Queue jumpTo(int index) {
    RangeError.checkValidIndex(index, entries, 'index');
    return _with(entries, index);
  }

  /// 拖動排序：把 [from] 的位置移到 [to]（移完之後的位置）。目前那首跟著
  /// 它的位置走；拖到目前那首上面的就算播過了。[currentIsUpNext]（臨時播放中）
  /// 時目前那首是 [currentIndex] 那一格，放到那一格的歌成為目前那首。
  Queue move(int from, int to, {bool currentIsUpNext = false}) {
    RangeError.checkValidIndex(from, entries, 'from');
    RangeError.checkValidIndex(to, entries, 'to');
    final current = this.current;
    final moved = [...entries];
    final entry = moved.removeAt(from);
    moved.insert(to, entry);
    // 隨機時拖動過的不回原位；目前那首例外，它在原順序裡的位置是關掉隨機
    // 時接著播的地方。
    final pin = shuffled && (currentIsUpNext || entry != current);
    final queue = _with(
      List.unmodifiable(moved),
      current == null
          ? null
          : currentIsUpNext
          ? currentIndex
          : moved.indexOf(current),
      original: pin ? _withoutId(_original!, entry.id) : null,
      pinned: pin ? {..._pinned, entry.id} : null,
      resume: pin ? _resumeWithout(entry.id) : _resume,
    );
    return currentIsUpNext ? queue._placedBefore(this) : queue;
  }

  /// 把 [index] 的位置移到下一個要播的位置：目前那首後面，[currentIsUpNext]
  /// （臨時播放中）時是目前那首那一格。它已經是目前那首時不動。
  Queue moveToNext(int index, {bool currentIsUpNext = false}) {
    RangeError.checkValidIndex(index, entries, 'index');
    final current = currentIndex;
    if (current == null || index == current) return this;
    if (currentIsUpNext) {
      // 播過的移過來：它前面少一首，那一格往前一格。
      return index > current
          ? move(index, current, currentIsUpNext: true)
          : move(index, current - 1).jumpTo(current - 1)._placedBefore(this);
    }
    // 移走之前在目前那首前面的，目前那首會往前一格，緊接在它後面還是 current。
    final to = index > current ? current + 1 : current;
    return index == to ? this : move(index, to);
  }

  /// 移除 [index] 之後目前那首會退到前一首：移除的是目前那首，它後面沒有歌、
  /// 前面有，也不會列表循環繞回第一首。
  bool stepsBackOnRemove(int index) =>
      index == currentIndex &&
      index == entries.length - 1 &&
      index > 0 &&
      repeat != Repeat.all;

  /// 移除 [index] 的位置。移除的是目前那首時，原本的下一首成為目前那首；
  /// 它已是最後一首時，列表循環照 [next] 繞回去（隨機時用 [random] 重新
  /// 打亂），否則退到前一首（[stepsBackOnRemove]）。
  Queue remove(int index, [Random? random]) {
    RangeError.checkValidIndex(index, entries, 'index');
    final remaining = [...entries];
    final removed = remaining.removeAt(index);
    final current = currentIndex;
    final int? newCurrent;
    if (current == null || index > current) {
      newCurrent = current;
    } else if (index < current || stepsBackOnRemove(index)) {
      newCurrent = current - 1;
    } else {
      newCurrent = index < remaining.length ? index : null;
    }
    final queue = _with(
      List.unmodifiable(remaining),
      newCurrent,
      original: shuffled ? _withoutId(_original!, removed.id) : null,
      pinned: {..._pinned}..remove(removed.id),
      resume: _resumeWithout(removed.id),
    );
    final wrapped =
        index == current &&
        newCurrent == null &&
        remaining.isNotEmpty &&
        repeat == Repeat.all;
    if (!wrapped) return queue;
    return shuffled ? queue._reshuffled(random) : queue.jumpTo(0);
  }

  /// 開隨機：目前那首移到最上方，其餘的（含播過的）打亂排在後面；沒有
  /// 目前那首時全部打亂。原順序留著，關掉隨機時恢復。
  Queue shuffle([Random? random]) {
    if (shuffled) return this;
    final current = this.current;
    final rest = [
      for (final entry in entries)
        if (entry != current) entry,
    ]..shuffle(random);
    return Queue._(
      List.unmodifiable([?current, ...rest]),
      current == null ? null : 0,
      _nextId,
      repeat: repeat,
      original: List.unmodifiable([for (final entry in entries) entry.id]),
    );
  }

  /// 新的一輪：全部重新打亂，從第一首開始；剛播完的那首不排第一。原順序
  /// 與拖動過的照舊。
  Queue _reshuffled(Random? random) {
    final finished = current;
    final round = [...entries]..shuffle(random);
    if (round.length > 1 && round.first == finished) {
      round.add(round.removeAt(0));
    }
    return _with(List.unmodifiable(round), 0, resume: null);
  }

  /// 關隨機：恢復原順序，目前那首留在它在原順序裡的位置，從那裡繼續。
  /// 隨機時拖動過或用「下一首播放」插進來的不回原位：還沒播的照播放順序
  /// 排在正在播的那首後面，已經播過的（播放順序在它前面）排在它前面，仍算
  /// 播過。正在播的就是其中一首時，這一組排在它前面最近一首原順序裡的曲目
  /// 後面；沒有目前那首時全部算播過，排在最後。
  ///
  /// 例外：正在播的那首是臨時播放時排到前面的（[_resume]），而它排在前面的
  /// 那首還沒播到，這一組就放在那首前面，從那裡接著播。
  Queue unshuffle() {
    final original = _original;
    if (original == null) return this;
    final byId = {for (final entry in entries) entry.id: entry};
    final restored = [for (final id in original) byId[id]!];
    final index = currentIndex;
    bool pinned(QueueEntry entry) => _pinned.contains(entry.id);
    if (index == null) {
      restored.addAll(entries.where(pinned));
    } else {
      final current = entries[index];
      final played = entries.take(index).where(pinned).toList();
      final upNext = entries.skip(index + 1).where(pinned).toList();
      // 還沒播到 [_resume] 那首；在最後面的話沒有可播過的。
      final resume = _resume;
      final ahead =
          resume == _atEnd ||
          entries.skip(index + 1).any((e) => e.id == resume);
      if (pinned(current) && ahead) {
        final at = resume == _atEnd
            ? restored.length
            : restored.indexOf(byId[resume]!);
        restored.insertAll(at, [...played, current, ...upNext]);
      } else if (pinned(current)) {
        final anchor = entries
            .take(index)
            .lastWhere((e) => !pinned(e), orElse: () => current);
        final at = anchor == current ? 0 : restored.indexOf(anchor) + 1;
        restored.insertAll(at, [...played, current, ...upNext]);
      } else {
        final at = restored.indexOf(current);
        restored
          ..insertAll(at + 1, upNext)
          ..insertAll(at, played);
      }
    }
    final current = this.current;
    return Queue._(
      List.unmodifiable(restored),
      current == null ? null : restored.indexOf(current),
      _nextId,
      repeat: repeat,
    );
  }

  /// 清空佇列。隨機照舊開著。
  Queue clear() => Queue._(
    const [],
    null,
    _nextId,
    repeat: repeat,
    original: shuffled ? const [] : null,
  );

  Queue _insert(int at, List<Track> tracks, {required bool pin}) {
    if (tracks.isEmpty) return this;
    final added = [
      for (var i = 0; i < tracks.length; i++)
        QueueEntry(_nextId + i, tracks[i]),
    ];
    final current = currentIndex;
    final addedIds = [for (final entry in added) entry.id];
    // 加在原順序最後面的，就是原本「最後面」接著要播的。
    final resume = !pin && _resume == _atEnd ? addedIds.first : _resume;
    return _with(
      List.unmodifiable([...entries]..insertAll(at, added)),
      current == null ? at : (at <= current ? current + added.length : current),
      nextId: _nextId + added.length,
      original: shuffled && !pin
          ? List.unmodifiable([..._original!, ...addedIds])
          : null,
      pinned: shuffled && pin ? {..._pinned, ...addedIds} : null,
      resume: resume,
    );
  }

  /// [before] 的目前那首還沒播，這個佇列把別首排到了它那一格：記下原順序裡
  /// 接著要播的是哪一首（[_resume]）。本來就是排到前面的（連著插）不改。
  Queue _placedBefore(Queue before) {
    final original = _original;
    final was = before.current;
    final now = current;
    if (original == null || was == null || now == null) return this;
    if (before._pinned.contains(was.id)) return this;
    final resume = original.contains(was.id)
        ? was.id
        : _after(before._original!, was.id);
    return _with(entries, currentIndex, resume: resume);
  }

  /// 把 [id] 移出原順序之後的 [_resume]：指著它的話改指它的下一首。
  int? _resumeWithout(int id) {
    final original = _original;
    return original != null && _resume == id ? _after(original, id) : _resume;
  }

  static int _after(List<int> original, int id) {
    final at = original.indexOf(id) + 1;
    return at < original.length ? original[at] : _atEnd;
  }

  /// 換掉 [entries] 與目前那首；沒給的（隨機狀態）照舊，[resume] 給 null 就是
  /// 清掉。
  Queue _with(
    List<QueueEntry> entries,
    int? currentIndex, {
    int? nextId,
    List<int>? original,
    Set<int>? pinned,
    Object? resume = _keep,
  }) {
    final pins = pinned ?? _pinned;
    final onPinned =
        currentIndex != null && pins.contains(entries[currentIndex].id);
    return Queue._(
      entries,
      currentIndex,
      nextId ?? _nextId,
      repeat: repeat,
      original: original ?? _original,
      pinned: pins,
      // 播到原順序裡的曲目時，接著要播的位置就是它自己。
      resume: !onPinned
          ? null
          : identical(resume, _keep)
          ? _resume
          : resume as int?,
    );
  }

  static const _keep = Object();

  static List<int> _withoutId(List<int> ids, int id) =>
      List.unmodifiable([...ids]..remove(id));

  @override
  String toString() => 'Queue($entries, current: $currentIndex)';
}
