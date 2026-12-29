import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/database.dart';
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

/// 上次關 App 時的佇列、臨時播放，與正在播的那首播到哪裡。
class SavedQueue {
  const SavedQueue(this.queue, this.position, {this.temporary});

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

  /// 讀回上次的佇列與臨時播放；兩樣都沒存過時是 null。存的佇列對不起來
  /// （例如檔案被改壞）時丟例外，由呼叫的人另存一份再清掉
  /// （`app/storage.dart`）。臨時播放讀不懂時只丟掉它、交給
  /// [onUnreadableTemporary]。
  Future<SavedQueue?> load({
    void Function(Object error)? onUnreadableTemporary,
  }) async {
    final saved = await _loadQueue();
    final values = {
      for (final row
          in await (_database.select(_database.settingEntries)..where(
                (s) => s.key.isIn(const [_temporaryKey, _temporaryPositionKey]),
              ))
              .get())
        row.key: row.value,
    };
    final raw = values[_temporaryKey];
    if (raw == null) return saved;
    final TemporaryPlay temporary;
    final Duration position;
    try {
      temporary = _decode(raw);
      position = Duration(
        milliseconds: int.parse(values[_temporaryPositionKey]!),
      );
    } catch (error) {
      onUnreadableTemporary?.call(error);
      await _clearTemporary();
      return saved;
    }
    return SavedQueue(
      saved?.queue ?? Queue.empty,
      position,
      temporary: temporary,
    );
  }

  Future<SavedQueue?> _loadQueue() async {
    final state = await (_database.select(
      _database.queueStates,
    )..where((s) => s.id.equals(_stateId))).getSingleOrNull();
    if (state == null) return null;
    final rows = await (_database.select(
      _database.queueEntries,
    )..orderBy([(e) => OrderingTerm.asc(e.playOrder)])).get();
    final original = state.shuffled
        ? ([
            for (final row in rows)
              if (row.originalOrder != null) row,
          ]..sort((a, b) => a.originalOrder!.compareTo(b.originalOrder!)))
        : null;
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
            ),
          ),
      ],
      currentEntryId: state.currentEntryId,
      nextEntryId: state.nextEntryId,
      repeat: state.repeat,
      originalOrder: original == null
          ? null
          : [for (final row in original) row.entryId],
      resumeBefore: int.tryParse(await _read(_resumeBeforeKey) ?? ''),
    );
    return SavedQueue(
      queue,
      state.currentEntryId == null
          ? Duration.zero
          : Duration(milliseconds: state.positionMs),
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

  /// 存整個佇列、臨時播放與正在播的那首播到哪裡。[entriesChanged] 是 false 時
  /// 不重寫每個位置，[temporaryChanged] 是 false 時不重寫臨時播放的曲目。臨時
  /// 播放時 [position] 是臨時那首的，佇列的進度記零（回到它時從頭播）。
  Future<void> save(
    Queue queue,
    TemporaryPlay? temporary,
    Duration position, {
    bool entriesChanged = true,
    bool temporaryChanged = true,
  }) => _database.transaction(() async {
    if (entriesChanged) {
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
            ),
        ]),
      );
    }
    await _database
        .into(_database.queueStates)
        .insertOnConflictUpdate(
          QueueStatesCompanion.insert(
            id: const Value(_stateId),
            currentEntryId: Value(queue.current?.id),
            nextEntryId: queue.nextEntryId,
            shuffled: queue.shuffled,
            repeat: queue.repeat,
            positionMs: temporary == null ? position.inMilliseconds : 0,
          ),
        );
    if (queue.resumeBefore case final id?) {
      await _write(_resumeBeforeKey, '$id');
    } else {
      await _delete(_resumeBeforeKey);
    }
    if (temporary == null) {
      if (temporaryChanged) await _clearTemporary();
      return;
    }
    if (temporaryChanged) {
      await _write(_temporaryKey, _encode(temporary));
    }
    await savePosition(position, temporary: true);
  });

  /// 只存正在播的那首播到哪裡；[temporary] 時是臨時播放的那首。存佇列的進度
  /// 時還沒存過佇列就什麼都不做。
  Future<void> savePosition(Duration position, {bool temporary = false}) =>
      temporary
      ? _write(_temporaryPositionKey, '${position.inMilliseconds}')
      : (_database.update(
          _database.queueStates,
        )..where((s) => s.id.equals(_stateId))).write(
          QueueStatesCompanion(positionMs: Value(position.inMilliseconds)),
        );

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
          ),
      ],
    );
  }
}
