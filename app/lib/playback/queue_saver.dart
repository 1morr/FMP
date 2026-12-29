import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/log/log.dart';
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

/// 決定什麼時候寫：佇列一變就寫；進度在呼叫的人說要馬上寫（換曲、暫停、
/// 狀態改變）時寫，播放中只在和上次寫的差到 [positionStep] 時寫，被硬關時
/// 最多少這麼多。寫入依序進行，失敗寫 log、不影響播放。
class QueueSaver {
  QueueSaver(this._store, this._log, SavedQueue? saved)
    : _savedQueue = saved?.queue,
      _savedTemporary = saved?.temporary,
      _savedPosition = saved?.position;

  final QueueStore _store;
  final Log _log;
  Queue? _savedQueue;
  TemporaryPlay? _savedTemporary;
  Duration? _savedPosition;

  /// 上次寫入失敗：整份重寫。
  bool _stale = false;
  Future<void> _last = Future.value();

  static const positionStep = Duration(seconds: 5);

  /// 目前排著的寫入都做完。
  Future<void> get idle => _last;

  /// 佇列或臨時播放變了：存起來，[position] 是正在播的那首（[temporary] 的，
  /// 否則佇列的目前那首）播到哪裡。[position] 是 null（還不知道）時，正在播的
  /// 沒換就沿用上次存的，換了就從頭。位置的順序沒變時不重寫每個位置。
  void changed(Queue queue, TemporaryPlay? temporary, Duration? position) {
    final previous = _savedQueue;
    final previousTemporary = _savedTemporary;
    final entriesChanged =
        _stale ||
        previous == null ||
        !identical(previous.entries, queue.entries) ||
        !identical(previous.originalOrder, queue.originalOrder);
    final temporaryChanged = _stale || !identical(previousTemporary, temporary);
    final samePlaying = temporary == null
        ? previousTemporary == null &&
              previous?.current?.id == queue.current?.id
        : identical(previousTemporary?.group, temporary.group) &&
              previousTemporary?.index == temporary.index;
    final at =
        position ?? (samePlaying ? _savedPosition : null) ?? Duration.zero;
    _savedQueue = queue;
    _savedTemporary = temporary;
    _savedPosition = at;
    _stale = false;
    _enqueue(
      () => _store.save(
        queue,
        temporary,
        at,
        entriesChanged: entriesChanged,
        temporaryChanged: temporaryChanged,
      ),
    );
  }

  /// 正在播的那首播到 [position]。[now] 時一有不同就寫，否則差到
  /// [positionStep] 才寫。
  void positionChanged(Duration position, {required bool now}) {
    final last = _savedPosition;
    if (last == position) return;
    if (!now && last != null && (position - last).abs() < positionStep) {
      return;
    }
    _savedPosition = position;
    final temporary = _savedTemporary != null;
    _enqueue(() => _store.savePosition(position, temporary: temporary));
  }

  void _enqueue(Future<void> Function() write) {
    _last = _last.then((_) => write()).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      // 整個佇列可能沒寫進去（交易已回滾）：下一次整份重寫，不只寫狀態那一列。
      _stale = true;
      _log.error(
        'Saving the queue failed',
        error: error,
        stackTrace: stackTrace,
      );
    });
  }
}
