import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/track_columns.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';

/// 保存排行榜的地方；沒有資料庫時是 null，不保存。
final chartStoreProvider = Provider<ChartStore?>(
  (ref) => switch (ref.watch(appDatabaseProvider)) {
    final database? => ChartStore(database),
    null => null,
  },
);

/// 每張榜最後一份存進資料庫（ARCHITECTURE〈快取〉）。
class ChartStore {
  ChartStore(this._database);

  final AppDatabase _database;

  /// 聽得到的歌記的字；和以前的版本沒記的（null）分開，才認得出該重抓的舊榜。
  static const _playable = 'playable';

  /// 存著的每一份榜。
  Future<Map<ChartRef, Chart>> load() async {
    final snapshots = await _database.select(_database.chartSnapshots).get();
    final rows = await _database
        .customSelect('SELECT * FROM chart_entries ORDER BY rank')
        .get();
    final tracks = <ChartRef, List<Track>>{};
    final outdated = <ChartRef>{};
    for (final row in rows) {
      final ref = (
        pluginId: row.read<String>('plugin_id'),
        chartId: row.read<String>('chart_id'),
      );
      final access = optionalText(row.data['access']);
      if (access == null) outdated.add(ref);
      (tracks[ref] ??= []).add(
        trackFromColumns(row, access: TrackAccess.named(access)),
      );
    }
    return {
      for (final ChartSnapshotRow(:pluginId, :chartId, :fetchedAt) in snapshots)
        (pluginId: pluginId, chartId: chartId): Chart(
          fetchedAt: DateTime.fromMillisecondsSinceEpoch(fetchedAt),
          tracks: tracks[(pluginId: pluginId, chartId: chartId)] ?? const [],
          outdated: outdated.contains((pluginId: pluginId, chartId: chartId)),
        ),
    };
  }

  /// 把 [ref] 那張換成 [chart]，同一個交易裡刪掉舊的。
  Future<void> save(ChartRef ref, Chart chart) => _database.transaction(
    () async {
      await (_database.delete(_database.chartEntries)..where(
            (e) =>
                e.pluginId.equals(ref.pluginId) & e.chartId.equals(ref.chartId),
          ))
          .go();
      await _database
          .into(_database.chartSnapshots)
          .insertOnConflictUpdate(
            ChartSnapshotsCompanion.insert(
              pluginId: ref.pluginId,
              chartId: ref.chartId,
              fetchedAt: chart.fetchedAt.millisecondsSinceEpoch,
            ),
          );
      await _database.batch(
        (batch) => batch.insertAll(_database.chartEntries, [
          for (final (rank, track) in chart.tracks.indexed)
            RawValuesInsertable<ChartEntryRow>({
              ...trackColumnValues(track),
              'chart_id': Variable(ref.chartId),
              'access': Variable(track.access?.name ?? _playable),
              'rank': Variable(rank),
            }),
        ]),
      );
    },
  );
}
