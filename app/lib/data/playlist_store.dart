import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/list_play_store.dart';
import 'package:fmp/data/sort_keys.dart';
import 'package:fmp/data/track_columns.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';

/// 保存歌單的地方；沒有資料庫時放在記憶體裡，照樣能用，關掉就沒有了。
final playlistStoreProvider = Provider<PlaylistStore>((ref) {
  if (ref.watch(appDatabaseProvider) case final database?) {
    return PlaylistStore(database);
  }
  final memory = AppDatabase.inMemory();
  ref.onDispose(memory.close);
  return PlaylistStore(memory);
});

/// 要動的歌單已經刪掉了。
class PlaylistGone implements Exception {
  const PlaylistGone();
}

/// 移除的曲目，連同原本的位置；交給 [PlaylistStore.putBack] 復原。
class RemovedTracks {
  const RemovedTracks._(this.playlist, this._order, this._rows);

  final LocalPlaylistRef playlist;

  /// 移除之前整張的順序。
  final List<TrackRef> _order;
  final Map<TrackRef, Map<String, Object?>> _rows;

  int get length => _rows.length;
}

/// 使用者的歌單。每個動作是一個交易，同一首在一張歌單裡只有一列。
class PlaylistStore {
  PlaylistStore(this._database);

  final AppDatabase _database;

  /// 所有歌單，照自己排的順序。
  Future<List<LocalPlaylist>> all() async {
    final rows = await _database.customSelect('''
SELECT p.id, p.name, p.created_at, p.used_at, first.cover_url, first.cover_large_url,
  (SELECT COUNT(*) FROM playlist_tracks WHERE playlist_id = p.id) AS tracks,
  (SELECT GROUP_CONCAT(DISTINCT plugin_id) FROM playlist_tracks
    WHERE playlist_id = p.id) AS sources
FROM playlists p LEFT JOIN playlist_tracks first ON first.rowid = (
  SELECT rowid FROM playlist_tracks WHERE playlist_id = p.id
  ORDER BY sort_key, rowid LIMIT 1)
ORDER BY p.sort_key, p.id''').get();
    return [
      for (final row in rows)
        LocalPlaylist(
          ref: LocalPlaylistRef(row.read<int>('id')),
          name: row.read<String>('name'),
          trackCount: row.read<int>('tracks'),
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row.read<int>('created_at'),
          ),
          usedAt: DateTime.fromMillisecondsSinceEpoch(row.read<int>('used_at')),
          coverUrl: optionalText(row.data['cover_url']),
          coverLargeUrl: optionalText(row.data['cover_large_url']),
          sources: {...?optionalText(row.data['sources'])?.split(',')},
        ),
    ];
  }

  /// [playlist] 的曲目，照歌單的順序；沒有這張歌單是空的。
  Future<List<Track>> tracks(LocalPlaylistRef playlist) async {
    final rows = await _database
        .customSelect(
          'SELECT * FROM playlist_tracks WHERE playlist_id = ? '
          'ORDER BY sort_key, rowid',
          variables: [Variable(playlist.id)],
        )
        .get();
    return [for (final row in rows) trackFromColumns(row)];
  }

  /// 已經有 [tracks] 每一首的歌單；[tracks] 是空的時一張都沒有。
  Future<Set<LocalPlaylistRef>> containing(Iterable<TrackRef> tracks) async {
    Set<LocalPlaylistRef>? having;
    for (final track in tracks.toSet()) {
      final rows = await _database
          .customSelect(
            'SELECT playlist_id FROM playlist_tracks '
            'WHERE plugin_id = ? AND track_id = ?',
            variables: [Variable(track.pluginId), Variable(track.trackId)],
          )
          .get();
      final here = {
        for (final row in rows) LocalPlaylistRef(row.read<int>('playlist_id')),
      };
      having = having?.intersection(here) ?? here;
      if (having.isEmpty) break;
    }
    return having ?? const {};
  }

  /// 建一張空的歌單，排在最前面。
  Future<LocalPlaylistRef> create(String name, DateTime at) =>
      _database.transaction(() async {
        final first = await _database
            .customSelect('SELECT MIN(sort_key) AS first FROM playlists')
            .getSingle();
        final id = await _database
            .into(_database.playlists)
            .insert(
              PlaylistsCompanion.insert(
                name: name,
                sortKey: sortKeysBetween(
                  null,
                  first.read<int?>('first'),
                  1,
                )!.single,
                createdAt: at.millisecondsSinceEpoch,
                usedAt: at.millisecondsSinceEpoch,
              ),
            );
        return LocalPlaylistRef(id);
      });

  Future<void> rename(LocalPlaylistRef playlist, String name) =>
      _update(playlist, PlaylistsCompanion(name: Value(name)));

  /// 刪掉 [playlist] 和裡面的曲目，連同它整份播過的次數。已經刪了就什麼都不做。
  Future<void> delete(LocalPlaylistRef playlist) =>
      _database.transaction(() async {
        await (_database.delete(
          _database.playlists,
        )..where((p) => p.id.equals(playlist.id))).go();
        await ListPlayStore(_database).forget(playlist);
      });

  /// 把 [playlist] 移到 [after] 的後面；[after] 是 null 是移到最前面。
  Future<void> move(LocalPlaylistRef playlist, {LocalPlaylistRef? after}) =>
      _database.transaction(() async {
        final rows = await _database
            .customSelect(
              'SELECT id AS row, sort_key FROM playlists ORDER BY sort_key, id',
            )
            .get();
        await _place('playlists', _ordered(rows), [
          playlist.id,
        ], after: after?.id);
      });

  /// 把 [tracks] 依序加到 [playlist] 最後面；已經在裡面的不再加，位置也不變。
  Future<AddedTracks> add(
    LocalPlaylistRef playlist,
    List<Track> tracks,
    DateTime at,
  ) => _database.transaction(() async {
    // 整批都已經在裡面也算用過：「加入歌單」照它排。
    await _update(
      playlist,
      PlaylistsCompanion(usedAt: Value(at.millisecondsSinceEpoch)),
    );
    final rows = await _rowsOf(playlist);
    final there = {for (final row in rows) _refOf(row.data)};
    final added = [
      for (final track in tracks)
        if (there.add(track.ref)) track,
    ];
    final keys = sortKeysBetween(
      rows.isEmpty ? null : rows.last.read<int>('sort_key'),
      null,
      added.length,
    )!;
    await _database.batch(
      (batch) => batch.insertAll(_database.playlistTracks, [
        for (final (i, track) in added.indexed)
          RawValuesInsertable<PlaylistTrackRow>({
            ...trackColumnValues(track),
            'playlist_id': Variable(playlist.id),
            'sort_key': Variable(keys[i]),
            'added_at': Variable(at.millisecondsSinceEpoch),
          }),
      ]),
    );
    return AddedTracks(
      added: [for (final track in added) track.ref],
      alreadyThere: tracks.length - added.length,
    );
  });

  /// 從 [playlist] 移除 [tracks]；不在裡面的略過。
  Future<RemovedTracks> remove(
    LocalPlaylistRef playlist,
    Iterable<TrackRef> tracks,
  ) => _database.transaction(() async {
    final going = tracks.toSet();
    final rows = await _database
        .customSelect(
          'SELECT * FROM playlist_tracks WHERE playlist_id = ? '
          'ORDER BY sort_key, rowid',
          variables: [Variable(playlist.id)],
        )
        .get();
    final removed = {
      for (final row in rows)
        if (_refOf(row.data) case final ref when going.contains(ref))
          ref: row.data,
    };
    await _database.batch((batch) {
      for (final ref in removed.keys) {
        batch.deleteWhere(
          _database.playlistTracks,
          (t) =>
              t.playlistId.equals(playlist.id) &
              t.pluginId.equals(ref.pluginId) &
              t.trackId.equals(ref.trackId),
        );
      }
    });
    return RemovedTracks._(playlist, [
      for (final row in rows) _refOf(row.data),
    ], removed);
  });

  /// 復原 [remove]：每一首放回原本在它前面、現在還在的那首後面；前面的都不在了就放到
  /// 後面那首的前面，兩邊都沒有就照原本的鍵。這段時間又加回來的不動；歌單刪掉了就丟
  /// [PlaylistGone]。
  Future<void> putBack(RemovedTracks removed) =>
      _database.transaction(() async {
        await _mustExist(removed.playlist);
        final rows = await _rowsOf(removed.playlist);
        final now = {for (final row in rows) _refOf(row.data)};
        final before = <TrackRef, List<TrackRef>>{};
        final after = <TrackRef, List<TrackRef>>{};
        TrackRef? last;
        var loose = <TrackRef>[];
        for (final ref in removed._order) {
          if (removed._rows.containsKey(ref)) {
            if (now.contains(ref)) continue;
            (last == null ? loose : after.putIfAbsent(last, () => [])).add(ref);
          } else if (now.contains(ref)) {
            if (last == null) {
              before[ref] = loose;
              loose = [];
            }
            last = ref;
          }
        }

        int keyOf(TrackRef ref) => removed._rows[ref]!['sort_key']! as int;
        // 整張的新順序；row 是 null 的是要放回來的。
        final order = <({TrackRef ref, int? row, int key})>[];
        void back(TrackRef ref) =>
            order.add((ref: ref, row: null, key: keyOf(ref)));
        for (final row in rows) {
          final ref = _refOf(row.data);
          final key = row.read<int>('sort_key');
          while (loose.isNotEmpty && keyOf(loose.first) < key) {
            back(loose.removeAt(0));
          }
          before[ref]?.forEach(back);
          order.add((ref: ref, row: row.read<int>('row'), key: key));
          after[ref]?.forEach(back);
        }
        loose.forEach(back);

        final keys = _fit(order);
        await _database.batch((batch) {
          for (final (i, item) in order.indexed) {
            if (item.row case final row?) {
              if (keys[i] == item.key) continue;
              batch.customStatement(
                'UPDATE playlist_tracks SET sort_key = ? WHERE rowid = ?',
                [keys[i], row],
              );
            } else {
              batch.insert(
                _database.playlistTracks,
                RawValuesInsertable<PlaylistTrackRow>({
                  for (final MapEntry(:key, :value)
                      in removed._rows[item.ref]!.entries)
                    key: Variable(value),
                  'sort_key': Variable(keys[i]),
                }),
              );
            }
          }
        });
      });

  /// [order] 每一項的鍵：原本的鍵還排得進去就不變，不然取前後的中間，塞不下就整張
  /// 重新編號。
  static List<int> _fit(List<({TrackRef ref, int? row, int key})> order) {
    final keys = [for (final item in order) item.key];
    for (var i = 0; i < order.length; i++) {
      if (order[i].row != null) continue;
      var end = i + 1;
      while (end < order.length && order[end].row == null) {
        end++;
      }
      final low = i == 0 ? null : keys[i - 1];
      final high = end == order.length ? null : keys[end];
      final around = [?low, ...keys.sublist(i, end), ?high];
      final fits = [
        for (var j = 1; j < around.length; j++) around[j - 1] < around[j],
      ].every((up) => up);
      if (!fits) {
        final between = sortKeysBetween(low, high, end - i);
        if (between == null) return sortKeysBetween(null, null, order.length)!;
        keys.setRange(i, end, between);
      }
      i = end;
    }
    return keys;
  }

  /// 把 [tracks] 依序移到 [after] 的後面；[after] 是 null 是移到最前面。
  Future<void> moveTracks(
    LocalPlaylistRef playlist,
    List<TrackRef> tracks, {
    TrackRef? after,
  }) => _database.transaction(() async {
    final rows = await _rowsOf(playlist);
    final ids = {
      for (final row in rows) _refOf(row.data): row.read<int>('row'),
    };
    // 移到一首已經不在的後面：不知道是哪裡，不動。
    if (after != null && !ids.containsKey(after)) return;
    await _place('playlist_tracks', _ordered(rows), [
      for (final track in tracks) ?ids[track],
    ], after: after == null ? null : ids[after]);
  });

  Future<List<QueryRow>> _rowsOf(LocalPlaylistRef playlist) => _database
      .customSelect(
        'SELECT rowid AS row, plugin_id, track_id, sort_key '
        'FROM playlist_tracks WHERE playlist_id = ? ORDER BY sort_key, rowid',
        variables: [Variable(playlist.id)],
      )
      .get();

  static TrackRef _refOf(Map<String, Object?> row) => TrackRef(
    pluginId: row['plugin_id']! as String,
    trackId: row['track_id']! as String,
  );

  static List<({int row, int key})> _ordered(List<QueryRow> rows) => [
    for (final row in rows)
      (row: row.read<int>('row'), key: row.read<int>('sort_key')),
  ];

  /// 把 [table] 的 [moving] 依序放到 [after] 後面。[ordered] 是現在的順序。平常只寫
  /// [moving]；中間塞不下時整張重新編號。
  Future<void> _place(
    String table,
    List<({int row, int key})> ordered,
    List<int> moving, {
    int? after,
  }) async {
    final known = {for (final row in ordered) row.row};
    final moved = {
      for (final row in moving)
        if (known.contains(row)) row,
    };
    if (moved.isEmpty || moved.contains(after)) return;
    final rest = [
      for (final row in ordered)
        if (!moved.contains(row.row)) row,
    ];
    final at = after == null
        ? 0
        : rest.indexWhere((row) => row.row == after) + 1;
    if (after != null && at == 0) return;
    final keys = sortKeysBetween(
      at == 0 ? null : rest[at - 1].key,
      at == rest.length ? null : rest[at].key,
      moved.length,
    );
    if (keys != null) return _writeKeys(table, moved, keys);
    final all = [for (final row in rest) row.row]..insertAll(at, moved);
    await _writeKeys(table, all, sortKeysBetween(null, null, all.length)!);
  }

  Future<void> _writeKeys(String table, Iterable<int> rows, List<int> keys) =>
      _database.batch((batch) {
        for (final (i, row) in rows.indexed) {
          batch.customStatement(
            'UPDATE $table SET sort_key = ? WHERE rowid = ?',
            [keys[i], row],
          );
        }
      });

  /// 改 [playlist] 那一列；沒有就丟 [PlaylistGone]。
  Future<void> _update(LocalPlaylistRef playlist, PlaylistsCompanion to) async {
    final changed = await (_database.update(
      _database.playlists,
    )..where((p) => p.id.equals(playlist.id))).write(to);
    if (changed == 0) throw const PlaylistGone();
  }

  Future<void> _mustExist(LocalPlaylistRef playlist) async {
    final row = await (_database.select(
      _database.playlists,
    )..where((p) => p.id.equals(playlist.id))).getSingleOrNull();
    if (row == null) throw const PlaylistGone();
  }
}
