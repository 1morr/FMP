import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';

/// 上次關 App 時的佇列、臨時播放與進度，`main` 啟動時讀回再 override 進來；
/// 沒有就是 null。`queueProvider` 從它的佇列開始，`playbackProvider` 停在那時
/// 正在播的那首（[SavedQueue.playing]）、不自動播（決定 0154）。
final savedQueueProvider = Provider<SavedQueue?>((ref) => null);

/// 把佇列與進度寫進 [QueueStore]；沒有資料庫時是 null。由 `QueueController`
/// 呼叫。
final queueSaverProvider = Provider<QueueSaver?>((ref) {
  final store = ref.watch(queueStoreProvider);
  if (store == null) return null;
  return QueueSaver(store, ref.read(logProvider), ref.read(savedQueueProvider));
});

/// 決定什麼時候寫。記著兩份狀態：想要存的最新狀態，和資料庫裡確定寫成功的
/// 狀態；真正寫的那一刻才比較兩者決定寫什麼（[QueueStore.write]），排隊中
/// 過期的中間狀態就略過了。同一個使用者動作裡的幾次改動因此是同一筆交易。
/// 寫入失敗（整筆回滾）寫 log、不影響播放，下一次自然整份補上。
///
/// 佇列與臨時播放一變就寫；進度在呼叫的人說要馬上寫（換曲、暫停、狀態改變）
/// 時寫，播放中只在和寫好的差到 [positionStep] 時寫，被硬關時最多少這麼多；
/// 上一次寫入失敗時，下一次進度更新就補寫。
class QueueSaver {
  QueueSaver(this._store, this._log, SavedQueue? saved)
    : _wanted = saved,
      _stored = saved == null || saved.stale ? null : saved;

  final QueueStore _store;
  final Log _log;
  SavedQueue? _wanted;

  /// 資料庫裡的；不知道（沒讀到東西，或有要清掉的）是 null。
  SavedQueue? _stored;

  /// 正在寫的那一份；沒有在寫是 null。
  SavedQueue? _writing;

  /// 上一次寫入失敗。
  bool _failed = false;
  bool _scheduled = false;
  Future<void> _last = Future.value();

  static const positionStep = Duration(seconds: 5);

  /// 目前排著的寫入都做完，含寫入失敗後補排的那一次。
  Future<void> get idle async {
    Future<void> last;
    do {
      last = _last;
      await last;
    } while (!identical(last, _last));
  }

  /// 佇列或臨時播放變了：存起來，[position] 是正在播的那首（[temporary] 的，
  /// 否則佇列的目前那首）播到哪裡。正在播的換了就從頭（[position] 那時還是
  /// 上一首的）；沒換而 [position] 是 null（還不知道）就沿用。
  void changed(Queue queue, TemporaryPlay? temporary, Duration? position) {
    final previous = _wanted;
    final samePlaying =
        previous != null &&
        (temporary == null
            ? previous.temporary == null &&
                  previous.queue.current?.id == queue.current?.id
            : identical(previous.temporary?.group, temporary.group) &&
                  previous.temporary?.index == temporary.index);
    _wanted = SavedQueue(
      queue,
      samePlaying ? position ?? previous.position : Duration.zero,
      temporary: temporary,
    );
    _schedule();
  }

  /// 正在播的那首播到 [position]。[now] 時一有不同就寫，否則差到
  /// [positionStep] 才寫。
  void positionChanged(Duration position, {required bool now}) {
    final wanted = _wanted;
    if (wanted == null) return;
    _wanted = SavedQueue(wanted.queue, position, temporary: wanted.temporary);
    // 有一筆正在寫的話，寫完後資料庫裡就是它：和它比。
    final written = (_writing ?? _stored)?.position;
    if (!_failed &&
        written != null &&
        (written == position ||
            !now && (position - written).abs() < positionStep)) {
      return;
    }
    _schedule();
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    // 排在現在這串同步的改動之後才跑：它們合成一筆。
    _last = _last.then((_) => _flush());
  }

  Future<void> _flush() async {
    _scheduled = false;
    final next = _writing = _wanted!;
    try {
      await _store.write(next, stored: _stored);
      _stored = next;
      _failed = false;
    } catch (error) {
      // 一直寫不進去時（磁碟滿）只記第一次，不隨每次進度刷 log。只記型別與
      // 錯誤碼：例外的內文有曲名與網址。
      if (!_failed) {
        _log.error('Saving the queue failed (${describeDatabaseError(error)})');
        // 寫的期間收到的進度是和這一份比過、沒有排的：補排一次。已經失敗
        // 過的話每次進度都會排，這裡不再排，寫不進去時才不會自己一直重試。
        if (!identical(_wanted, next)) _schedule();
      }
      _failed = true;
    } finally {
      _writing = null;
    }
  }
}
