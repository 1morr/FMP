import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/track_columns.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';

/// 保存佇列的地方；沒有資料庫時是 null，不保存。
final queueStoreProvider = Provider<QueueStore?>(
  (ref) => switch (ref.watch(appDatabaseProvider)) {
    final database? => QueueStore(database),
    null => null,
  },
);

/// 佇列、臨時播放，與正在播的那首播到哪裡：讀回來的上次狀態，也是
/// [QueueStore.write] 要寫的狀態。
class SavedQueue {
  const SavedQueue(
    this.queue,
    this.position, {
    this.temporary,
    this.stale = false,
  });

  /// 資料庫裡有讀不懂或沒人用的東西：下一次存檔整份重寫。
  final bool stale;

  final Queue queue;

  /// 那時的臨時播放；不在臨時播放是 null。
  final TemporaryPlay? temporary;

  /// 正在播的那首（[playing]）播到哪裡；沒有正在播的時是零。
  final Duration position;

  /// 那時正在播的那首：臨時播放的，否則佇列的目前那首。
  Track? get playing => temporary?.track ?? queue.current?.track;
}

/// 佇列與進度存進資料庫、啟動時讀回（決定 0154）。臨時播放存在鍵值的設定表
/// （一筆 JSON 是整組曲目與播到第幾個，另一筆是播到哪裡），和佇列的進度分開：
/// 讀不懂時只丟掉它，佇列照原樣。
class QueueStore {
  QueueStore(this._database);

  final AppDatabase _database;

  static const _stateId = 0;
  static const _temporaryKey = 'playback.temporaryPlay';
  static const _temporaryPositionKey = 'playback.temporaryPlayPositionMs';
  static const _resumeBeforeKey = 'playback.queueResumeBefore';

  /// 存的位置超過這個（或是負的）就是壞了。
  static const _maxPositionMs = 365 * 24 * 60 * 60 * 1000;

  /// 讀回上次的佇列與臨時播放；兩樣都沒存過時是 null。只讀不寫。
  ///
  /// 存的佇列對不起來（例如檔案被改壞）時丟例外，由呼叫的人另存一份再清掉
  /// （`app/storage.dart`）。其他的壞資料不影響佇列，只在 [SavedQueue.stale]
  /// 做記號、下一次存檔清掉：讀不懂的臨時播放（交給
  /// [onUnreadableTemporary]）、不在合理範圍的位置、沒人用的鍵。
  Future<SavedQueue?> load({
    void Function(Object error)? onUnreadableTemporary,
  }) async {
    final saved = await _loadQueue();
    TemporaryPlay? temporary;
    var position = Duration.zero;
    var stale = false;
    try {
      final raw = await _read(_temporaryKey);
      final rawPosition = await _read(_temporaryPositionKey);
      if (raw == null) {
        stale = rawPosition != null;
      } else {
        temporary = _decode(raw);
        position = _position(int.parse(rawPosition!))!;
      }
    } catch (error) {
      onUnreadableTemporary?.call(error);
      temporary = null;
      stale = true;
    }
    if (temporary != null) {
      return SavedQueue(
        saved?.queue ?? Queue.empty,
        position,
        temporary: temporary,
        stale: saved?.stale ?? false,
      );
    }
    if (saved == null || !stale) return saved;
    return SavedQueue(saved.queue, saved.position, stale: true);
  }

  static Duration? _position(int ms) =>
      ms < 0 || ms > _maxPositionMs ? null : Duration(milliseconds: ms);

  Future<SavedQueue?> _loadQueue() async {
    final state = await (_database.select(
      _database.queueStates,
    )..where((s) => s.id.equals(_stateId))).getSingleOrNull();
    if (state == null) return null;
    // 這三欄讀不懂時只當成不知道；其他欄位照舊，壞了就是整個佇列對不起來。
    final rows = [
      for (final row
          in await _database
              .customSelect('SELECT * FROM queue_entries ORDER BY play_order')
              .get())
        _database.queueEntries.map({
          ...row.data,
          'play_count': optionalInt(row.data['play_count']),
          'part_count': optionalInt(row.data['part_count'], min: 1),
          'url': optionalText(row.data['url']),
        }),
    ];
    final original = state.shuffled
        ? ([
            for (final row in rows)
              if (row.originalOrder != null) row,
          ]..sort((a, b) => a.originalOrder!.compareTo(b.originalOrder!)))
        : null;
    // 讀不到這個記號只是關掉隨機時少一個定位，不能讓整個佇列讀不回來。
    String? resumeBefore;
    var stale = false;
    try {
      resumeBefore = await _read(_resumeBeforeKey);
    } catch (_) {
      stale = true;
    }
    final queue = Queue.restore(
      entries: [
        for (final row in rows)
          QueueEntry(
            row.entryId,
            Track(
              ref: TrackRef(pluginId: row.pluginId, trackId: row.trackId),
              title: row.title,
              author: row.author,
              duration: switch (row.durationMs) {
                final ms? => Duration(milliseconds: ms),
                null => null,
              },
              coverUrl: row.coverUrl,
              coverLargeUrl: row.coverLargeUrl,
              playCount: row.playCount,
              partCount: row.partCount,
              url: row.url,
            ),
          ),
      ],
      currentEntryId: state.currentEntryId,
      nextEntryId: state.nextEntryId,
      repeat: state.repeat,
      originalOrder: original == null
          ? null
          : [for (final row in original) row.entryId],
      resumeBefore: int.tryParse(resumeBefore ?? ''),
    );
    final position = state.currentEntryId == null
        ? Duration.zero
        : _position(state.positionMs);
    return SavedQueue(
      queue,
      position ?? Duration.zero,
      // 記號沒用上（指到不存在的歌，或不是現在用得到的）。
      stale:
          stale ||
          position == null ||
          resumeBefore != null && queue.resumeBefore == null,
    );
  }

  /// 清掉存的佇列與臨時播放（讀不回來、已另存一份之後）。
  Future<void> clear() => _database.transaction(() async {
    await _database.delete(_database.queueEntries).go();
    await _database.delete(_database.queueStates).go();
    await _clearTemporary();
    await _delete(_resumeBeforeKey);
  });

  Future<void> _clearTemporary() =>
      (_database.delete(_database.settingEntries)..where(
            (s) => s.key.isIn(const [_temporaryKey, _temporaryPositionKey]),
          ))
          .go();

  /// 在一筆交易裡把資料庫從 [stored] 改成 [next]，只寫不一樣的部分；[stored]
  /// 是 null（不知道資料庫裡有什麼）時整份重寫。
  ///
  /// [SavedQueue.position] 是正在播的那首的。臨時播放時佇列的進度記零（回到
  /// 它時從頭播）。
  Future<void> write(SavedQueue next, {SavedQueue? stored}) {
    final queue = next.queue;
    final temporary = next.temporary;
    final entriesChanged =
        stored == null ||
        !identical(stored.queue.entries, queue.entries) ||
        !identical(stored.queue.originalOrder, queue.originalOrder);
    return _database.transaction(() async {
      if (entriesChanged) await _writeEntries(queue);
      if (stored == null || _state(stored) != _state(next)) {
        final state = _state(next);
        await _database
            .into(_database.queueStates)
            .insertOnConflictUpdate(
              QueueStatesCompanion.insert(
                id: const Value(_stateId),
                currentEntryId: Value(state.current),
                nextEntryId: state.nextId,
                shuffled: state.shuffled,
                repeat: state.repeat,
                positionMs: state.positionMs,
              ),
            );
      }
      if (stored == null || stored.queue.resumeBefore != queue.resumeBefore) {
        if (queue.resumeBefore case final id?) {
          await _write(_resumeBeforeKey, '$id');
        } else {
          await _delete(_resumeBeforeKey);
        }
      }
      final recordChanged =
          stored == null || !identical(stored.temporary, temporary);
      if (temporary == null) {
        if (recordChanged) await _clearTemporary();
        return;
      }
      if (recordChanged) await _write(_temporaryKey, _encode(temporary));
      if (recordChanged || stored.position != next.position) {
        await _write(_temporaryPositionKey, '${next.position.inMilliseconds}');
      }
    });
  }

  static ({
    int? current,
    int nextId,
    bool shuffled,
    Repeat repeat,
    int positionMs,
  })
  _state(SavedQueue saved) => (
    current: saved.queue.current?.id,
    nextId: saved.queue.nextEntryId,
    shuffled: saved.queue.shuffled,
    repeat: saved.queue.repeat,
    positionMs: saved.temporary == null ? saved.position.inMilliseconds : 0,
  );

  Future<void> _writeEntries(Queue queue) async {
    await _database.delete(_database.queueEntries).go();
    final original = {
      for (final (i, id) in (queue.originalOrder ?? const <int>[]).indexed)
        id: i,
    };
    await _database.batch(
      (batch) => batch.insertAll(_database.queueEntries, [
        for (final (i, entry) in queue.entries.indexed)
          QueueEntriesCompanion.insert(
            entryId: Value(entry.id),
            playOrder: i,
            originalOrder: Value(original[entry.id]),
            pluginId: entry.track.ref.pluginId,
            trackId: entry.track.ref.trackId,
            title: entry.track.title,
            author: entry.track.author,
            durationMs: Value(entry.track.duration?.inMilliseconds),
            coverUrl: Value(entry.track.coverUrl),
            coverLargeUrl: Value(entry.track.coverLargeUrl),
            playCount: Value(entry.track.playCount),
            partCount: Value(entry.track.partCount),
            url: Value(entry.track.url),
          ),
      ]),
    );
  }

  Future<String?> _read(String key) async => (await (_database.select(
    _database.settingEntries,
  )..where((s) => s.key.equals(key))).getSingleOrNull())?.value;

  Future<void> _delete(String key) => (_database.delete(
    _database.settingEntries,
  )..where((s) => s.key.equals(key))).go();

  Future<void> _write(String key, String value) => _database
      .into(_database.settingEntries)
      .insertOnConflictUpdate(
        SettingEntriesCompanion.insert(key: key, value: value),
      );

  static String _encode(TemporaryPlay temporary) => jsonEncode({
    'index': temporary.index,
    'stopEntryId': temporary.stopEntryId,
    'tracks': [
      for (final track in temporary.group)
        {
          'pluginId': track.ref.pluginId,
          'trackId': track.ref.trackId,
          'title': track.title,
          'author': track.author,
          'durationMs': track.duration?.inMilliseconds,
          'coverUrl': track.coverUrl,
          'coverLargeUrl': track.coverLargeUrl,
          'playCount': track.playCount,
          'partCount': track.partCount,
          'url': track.url,
        },
    ],
  });

  static TemporaryPlay _decode(String raw) {
    final json = jsonDecode(raw) as Map<String, Object?>;
    return TemporaryPlay.restore(
      index: json['index']! as int,
      stopEntryId: json['stopEntryId'] as int?,
      group: [
        for (final track
            in (json['tracks']! as List).cast<Map<String, Object?>>())
          Track(
            ref: TrackRef(
              pluginId: track['pluginId']! as String,
              trackId: track['trackId']! as String,
            ),
            title: track['title']! as String,
            author: track['author']! as String,
            duration: switch (track['durationMs'] as int?) {
              final ms? => Duration(milliseconds: ms),
              null => null,
            },
            coverUrl: track['coverUrl'] as String?,
            coverLargeUrl: track['coverLargeUrl'] as String?,
            playCount: optionalInt(track['playCount']),
            partCount: optionalInt(track['partCount'], min: 1),
            url: optionalText(track['url']),
          ),
      ],
    );
  }
}
