import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';

/// 臨時播放（`GLOSSARY.md`）：在佇列之外播的那首（或一組分 P）。
///
/// 一組分 P 整組當成一首（brief〈播放〉）：組內播完一個接下一個、上一首與
/// 下一首在組內移動，整組播完或走出兩端才回佇列。單獨一首是只有一個的組。
///
/// 回到的是佇列的目前那首，從頭播（決定 0154）。臨時播放時目前那首是「接下來」
/// 的第一首，和其他歌一樣能拖動、移除，換上來的是哪首就回到哪首。換上來的是
/// 已經播過的前一首時（[Queue.stepsBackOnRemove]）停在它的開頭、不出聲
/// （[stopsAt]）；這件事屬於這一次臨時播放，它結束就跟著沒了。
class TemporaryPlay {
  const TemporaryPlay._(this.group, this.index, this.stopEntryId);

  /// 臨時播放 [group]，從第 [start] 個開始。已在臨時播放中（[previous] 不是
  /// null）時只換曲目，保留要不要停住。[group] 不能是空的。
  factory TemporaryPlay.start(
    List<Track> group, {
    int start = 0,
    TemporaryPlay? previous,
  }) => TemporaryPlay.restore(
    group: group,
    index: start,
    stopEntryId: previous?.stopEntryId,
  );

  /// 從保存的狀態還原（`data/` 讀回時用）；[group] 是空的或 [index] 超出範圍時
  /// 丟 [RangeError]。
  factory TemporaryPlay.restore({
    required List<Track> group,
    required int index,
    required int? stopEntryId,
  }) {
    RangeError.checkValidIndex(index, group, 'index');
    return TemporaryPlay._(List.unmodifiable(group), index, stopEntryId);
  }

  /// 這次臨時播放的整組曲目；單獨一首時只有一個。
  final List<Track> group;

  /// 正在播 [group] 的第幾個。
  final int index;

  /// 回到這個佇列位置（[QueueEntry.id]）時停住；沒有是 null。
  final int? stopEntryId;

  /// 在佇列之外播的曲目。
  Track get track => group[index];

  /// 組內的下一個；已是最後一個時是 null（該回佇列了）。
  TemporaryPlay? get next => index + 1 < group.length
      ? TemporaryPlay._(group, index + 1, stopEntryId)
      : null;

  /// 組內的上一個；已是第一個時是 null（該回佇列了）。
  TemporaryPlay? get previous =>
      index > 0 ? TemporaryPlay._(group, index - 1, stopEntryId) : null;

  /// 要回去的那首被移除、退到播過的前一首 [target]：回到它時停住。
  TemporaryPlay stoppingAt(QueueEntry target) =>
      TemporaryPlay._(group, index, target.id);

  /// 播完、按上一首或下一首回到 [target] 時停在它的開頭、不出聲。目前那首後來
  /// 又換了別首就不算。
  bool stopsAt(QueueEntry target) => target.id == stopEntryId;
}

/// 正在播的是哪一個：臨時播放的那組與第幾個，否則佇列的那一格
/// （[QueueEntry.id]）；沒有是 null。只能拿來比是不是同一個：同一首曲目可以排
/// 好幾次、也可以同時臨時播放，比曲目分不出來。
Object? playingItem(Queue queue, TemporaryPlay? temporary) =>
    temporary == null ? queue.current?.id : (temporary.group, temporary.index);
