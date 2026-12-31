import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/track_columns.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';

/// 遠端歌單的快取；沒有資料庫時是 null，不保存。
final remotePlaylistStoreProvider = Provider<RemotePlaylistStore?>(
  (ref) => switch (ref.watch(appDatabaseProvider)) {
    final database? => RemotePlaylistStore(database),
    null => null,
  },
);

/// 推薦歌單與最近打開的遠端歌單存進資料庫（ARCHITECTURE〈快取〉）。
class RemotePlaylistStore {
  RemotePlaylistStore(this._database, {this.keep = 20});

  final AppDatabase _database;

  /// 最多留幾張歌單的內容。
  final int keep;

  /// 存著的推薦歌單，插件 id 對那一批。
  Future<Map<String, RecommendedPlaylists>> loadRecommended() async {
    final snapshots = await _database
        .customSelect('SELECT * FROM recommendation_snapshots')
        .get();
    final rows = await _database
        .customSelect('SELECT * FROM recommendation_entries ORDER BY rank')
        .get();
    return {
      for (final snapshot in snapshots)
        snapshot.read<String>('plugin_id'): RecommendedPlaylists(
          fetchedAt: _time(snapshot, 'fetched_at'),
          playlists: [
            for (final row in rows)
              if (row.data['plugin_id'] == snapshot.data['plugin_id'])
                _playlist(row),
          ],
        ),
    };
  }

  /// 把 [pluginId] 的推薦歌單換成 [recommended]。
  Future<void> saveRecommended(
    String pluginId,
    RecommendedPlaylists recommended,
  ) => _database.transaction(() async {
    await (_database.delete(
      _database.recommendationEntries,
    )..where((e) => e.pluginId.equals(pluginId))).go();
    await _database
        .into(_database.recommendationSnapshots)
        .insertOnConflictUpdate(
          RecommendationSnapshotsCompanion.insert(
            pluginId: pluginId,
            fetchedAt: recommended.fetchedAt.millisecondsSinceEpoch,
          ),
        );
    await _database.batch(
      (batch) => batch.insertAll(_database.recommendationEntries, [
        for (final (rank, playlist) in recommended.playlists.indexed)
          RawValuesInsertable<RecommendationEntryRow>({
            ..._playlistValues(playlist),
            'rank': Variable(rank),
          }),
      ]),
    );
  });

  /// 存著的 [ref]，並記下在 [openedAt] 打開過。沒有，或曲目少了，都是 null。
  Future<RemotePlaylistContents?> open(
    RemotePlaylistRef ref,
    DateTime openedAt,
  ) => _database.transaction(() async {
    final key = [Variable(ref.pluginId), Variable(ref.playlistId)];
    final row = await _database
        .customSelect(
          'SELECT * FROM cached_playlists '
          'WHERE plugin_id = ? AND playlist_id = ?',
          variables: key,
        )
        .getSingleOrNull();
    if (row == null) return null;
    final tracks = await _database
        .customSelect(
          'SELECT * FROM cached_playlist_tracks '
          'WHERE plugin_id = ? AND playlist_id = ? ORDER BY position',
          variables: key,
        )
        .get();
    if (tracks.length != row.read<int>('stored_tracks')) return null;
    await (_database.update(_database.cachedPlaylists)..where(
          (p) =>
              p.pluginId.equals(ref.pluginId) &
              p.playlistId.equals(ref.playlistId),
        ))
        .write(
          CachedPlaylistsCompanion(
            openedAt: Value(openedAt.millisecondsSinceEpoch),
          ),
        );
    return RemotePlaylistContents(
      playlist: _playlist(row),
      tracks: [
        for (final track in tracks)
          trackFromColumns(
            track,
            // 舊的快取沒有這一欄，當成不知道。
            access: TrackAccess.named(optionalText(track.data['access'])),
          ),
      ],
      unavailableCount: row.read<int>('unavailable_count'),
      stoppedEarly: row.read<bool>('stopped_early'),
      fetchedAt: _time(row, 'fetched_at'),
    );
  });

  /// 存著的歌單裡 [pluginId] 的歌，隨機 [limit] 首，現在聽不到的不算。
  Future<List<Track>> someTracks(String pluginId, int limit) async => [
    for (final row
        in await _database
            .customSelect(
              'SELECT * FROM cached_playlist_tracks '
              'WHERE plugin_id = ? AND access IS NULL '
              'ORDER BY random() LIMIT ?',
              variables: [Variable(pluginId), Variable(limit)],
            )
            .get())
      trackFromColumns(row),
  ];

  /// 存著的歌單標了現在聽不到的歌；在另一張裡沒標的也算。
  Future<List<TrackRef>> lockedTracks() async => [
    for (final row
        in await _database
            .customSelect(
              'SELECT DISTINCT plugin_id, track_id FROM cached_playlist_tracks '
              'WHERE access IS NOT NULL',
            )
            .get())
      TrackRef(
        pluginId: row.read<String>('plugin_id'),
        trackId: row.read<String>('track_id'),
      ),
  ];

  /// 存 [contents]，換掉舊的那份，並丟掉最近 [keep] 張以外的。
  Future<void> save(RemotePlaylistContents contents, DateTime openedAt) =>
      _database.transaction(() async {
        final RemotePlaylistRef(:pluginId, :playlistId) = contents.playlist.ref;
        await _delete(pluginId, playlistId);
        await _database
            .into(_database.cachedPlaylists)
            .insert(
              RawValuesInsertable({
                ..._playlistValues(contents.playlist),
                'unavailable_count': Variable(contents.unavailableCount),
                'stopped_early': Variable(contents.stoppedEarly),
                'stored_tracks': Variable(contents.tracks.length),
                'fetched_at': Variable(
                  contents.fetchedAt.millisecondsSinceEpoch,
                ),
                'opened_at': Variable(openedAt.millisecondsSinceEpoch),
              }),
            );
        // 組列在主 isolate：分段做，中間讓畫面畫得到下一格。
        const chunk = 250;
        for (var from = 0; from < contents.tracks.length; from += chunk) {
          await Future<void>.delayed(Duration.zero);
          await _database.batch(
            (batch) => batch.insertAll(_database.cachedPlaylistTracks, [
              for (final (i, track)
                  in contents.tracks.skip(from).take(chunk).indexed)
                RawValuesInsertable<CachedPlaylistTrackRow>({
                  ...trackColumnValues(track),
                  'access': Variable(track.access?.name),
                  'playlist_id': Variable(playlistId),
                  'position': Variable(from + i),
                }),
            ]),
          );
        }
        await _database.customStatement(
          'DELETE FROM cached_playlists WHERE rowid IN ('
          'SELECT rowid FROM cached_playlists '
          'ORDER BY opened_at DESC LIMIT -1 OFFSET ?)',
          [keep],
        );
        await _database.customStatement(
          'DELETE FROM cached_playlist_tracks WHERE NOT EXISTS ('
          'SELECT 1 FROM cached_playlists p '
          'WHERE p.plugin_id = cached_playlist_tracks.plugin_id '
          'AND p.playlist_id = cached_playlist_tracks.playlist_id)',
        );
      });

  Future<void> _delete(String pluginId, String playlistId) async {
    await (_database.delete(_database.cachedPlaylistTracks)..where(
          (t) => t.pluginId.equals(pluginId) & t.playlistId.equals(playlistId),
        ))
        .go();
    await (_database.delete(_database.cachedPlaylists)..where(
          (p) => p.pluginId.equals(pluginId) & p.playlistId.equals(playlistId),
        ))
        .go();
  }

  static DateTime _time(QueryRow row, String column) =>
      DateTime.fromMillisecondsSinceEpoch(row.read<int>(column));

  static Map<String, Expression> _playlistValues(RemotePlaylist playlist) => {
    'plugin_id': Variable(playlist.ref.pluginId),
    'playlist_id': Variable(playlist.ref.playlistId),
    'title': Variable(playlist.title),
    'author': Variable(playlist.author),
    'description': Variable(playlist.description),
    'cover_url': Variable(playlist.coverUrl),
    'cover_large_url': Variable(playlist.coverLargeUrl),
    'track_count': Variable(playlist.trackCount),
    'play_count': Variable(playlist.playCount),
    'url': Variable(playlist.url),
  };

  static RemotePlaylist _playlist(QueryRow row) => RemotePlaylist(
    ref: RemotePlaylistRef(
      pluginId: row.read<String>('plugin_id'),
      playlistId: row.read<String>('playlist_id'),
    ),
    title: row.read<String>('title'),
    author: optionalText(row.data['author']),
    description: optionalText(row.data['description']),
    coverUrl: optionalText(row.data['cover_url']),
    coverLargeUrl: optionalText(row.data['cover_large_url']),
    trackCount: optionalInt(row.data['track_count']),
    playCount: optionalInt(row.data['play_count']),
    url: optionalText(row.data['url']),
  );
}
