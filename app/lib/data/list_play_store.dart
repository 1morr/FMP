import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/track_columns.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/played_list.dart';
import 'package:fmp/domain/remote_playlist.dart';

/// 保存整份播次數的地方；沒有資料庫時是 null，不保存。
final listPlayStoreProvider = Provider<ListPlayStore?>(
  (ref) => switch (ref.watch(appDatabaseProvider)) {
    final database? => ListPlayStore(database),
    null => null,
  },
);

/// 每張歌單、榜整份播過幾次。
class ListPlayStore {
  ListPlayStore(this._database);

  final AppDatabase _database;

  static const _chart = 'chart';
  static const _playlist = 'playlist';

  /// 播過的每一份；認不得的種類（較新的版本寫的）略過。
  Future<List<PlayedList>> load() async {
    final rows = await _database.select(_database.listPlays).get();
    return [
      for (final row in rows)
        if (switch (row.kind) {
              _chart => (pluginId: row.pluginId, chartId: row.listId),
              _playlist => RemotePlaylistRef(
                pluginId: row.pluginId,
                playlistId: row.listId,
              ),
              _ => null,
            }
            case final Object list)
          PlayedList(
            list: list,
            title: row.title,
            coverUrl: optionalText(row.coverUrl),
            coverLargeUrl: optionalText(row.coverLargeUrl),
            plays: row.plays,
            lastPlayedAt: DateTime.fromMillisecondsSinceEpoch(row.lastPlayedAt),
          ),
    ];
  }

  static (String, String, String) _keyOf(Object list) => switch (list) {
    final ChartRef chart => (_chart, chart.pluginId, chart.chartId),
    final RemotePlaylistRef list => (_playlist, list.pluginId, list.playlistId),
    _ => throw ArgumentError.value(list, 'list'),
  };

  /// 刪掉 [list] 的次數；沒播過就什麼都不做。
  Future<void> forget(Object list) async {
    final (kind, pluginId, listId) = _keyOf(list);
    await (_database.delete(_database.listPlays)..where(
          (p) =>
              p.kind.equals(kind) &
              p.pluginId.equals(pluginId) &
              p.listId.equals(listId),
        ))
        .go();
  }

  /// [played] 又播了一次：次數在資料庫裡加一，名稱、封面與時間換成這次的。
  Future<void> record(PlayedList played) {
    final (kind, pluginId, listId) = _keyOf(played.list);
    final at = played.lastPlayedAt.millisecondsSinceEpoch;
    return _database
        .into(_database.listPlays)
        .insert(
          ListPlaysCompanion.insert(
            kind: kind,
            pluginId: pluginId,
            listId: listId,
            title: played.title,
            coverUrl: Value(played.coverUrl),
            coverLargeUrl: Value(played.coverLargeUrl),
            plays: 1,
            lastPlayedAt: at,
          ),
          onConflict: DoUpdate(
            (old) => ListPlaysCompanion.custom(
              title: Variable(played.title),
              coverUrl: Variable(played.coverUrl),
              coverLargeUrl: Variable(played.coverLargeUrl),
              plays: old.plays + const Constant(1),
              lastPlayedAt: Variable(at),
            ),
          ),
        );
  }
}
