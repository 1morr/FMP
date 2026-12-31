import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/track_columns.dart';
import 'package:fmp/domain/track.dart';

/// 保存播放紀錄的地方；沒有資料庫時是 null，不保存。
final playHistoryStoreProvider = Provider<PlayHistoryStore?>(
  (ref) => switch (ref.watch(appDatabaseProvider)) {
    final database? => PlayHistoryStore(database),
    null => null,
  },
);

/// 播放紀錄存進資料庫、啟動時讀回最近聽的。
class PlayHistoryStore {
  PlayHistoryStore(this._database, {this.keep = 10000});

  final AppDatabase _database;

  /// 最多保留幾筆，超過刪最舊的（沿用舊版的預設）。
  final int keep;

  /// 最近聽的 [limit] 首，新到舊；同一首只算最近的那一次。
  Future<List<Track>> recent(int limit) async => [
    for (final (:track, at: _) in await heard(limit)) track,
  ];

  /// [recent] 加上那一次的時間。
  Future<List<({Track track, DateTime at})>> heard(int limit) async {
    final rows = await _database
        .customSelect(
          'SELECT * FROM play_history_entries WHERE id IN ('
          'SELECT MAX(id) FROM play_history_entries '
          'GROUP BY plugin_id, track_id ORDER BY MAX(id) DESC LIMIT ?) '
          'ORDER BY id DESC',
          variables: [Variable(limit)],
          readsFrom: {_database.playHistoryEntries},
        )
        .get();
    return [
      for (final row in rows)
        (
          track: trackFromColumns(row),
          at: DateTime.fromMillisecondsSinceEpoch(row.read<int>('played_at')),
        ),
    ];
  }

  /// 記下 [track] 在 [at] 開始出聲。同一個交易裡刪掉 [keep] 筆以前的：id 是
  /// 連號，照 id 算、走主鍵，不掃整張表。
  Future<void> record(Track track, DateTime at) =>
      _database.transaction(() async {
        final id = await _database
            .into(_database.playHistoryEntries)
            .insert(
              RawValuesInsertable({
                ...trackColumnValues(track),
                'played_at': Variable(at.millisecondsSinceEpoch),
              }),
            );
        await (_database.delete(
          _database.playHistoryEntries,
        )..where((e) => e.id.isSmallerOrEqualValue(id - keep))).go();
      });

  Future<void> clear() => _database.delete(_database.playHistoryEntries).go();
}
