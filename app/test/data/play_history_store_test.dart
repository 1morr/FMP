import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/domain/track.dart';

/// 播放紀錄的表（決定 0136）：每次播放一列，讀的時候合併同一首。
void main() {
  late AppDatabase database;
  late PlayHistoryStore store;
  final at = DateTime.utc(2026, 12, 30, 12);

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    store = PlayHistoryStore(database, keep: 5);
  });
  tearDown(() => database.close());

  Track track(String id, {String plugin = 'p', String? title}) => Track(
    ref: TrackRef(pluginId: plugin, trackId: id),
    title: title ?? id,
    author: 'A',
  );
  Future<List<String>> recent([int limit = 8]) async => [
    for (final t in await store.recent(limit)) t.ref.logId,
  ];
  Future<List<int>> ids() async => [
    for (final row in await database.select(database.playHistoryEntries).get())
      row.id,
  ];

  test('every play is a row; the same track is read once, at its latest play '
      'and as it was then', () async {
    await store.record(track('a', title: 'old'), at);
    await store.record(track('b'), at);
    await store.record(track('a', title: 'new'), at);
    await store.record(track('a', plugin: 'q'), at);

    expect(await ids(), hasLength(4));
    expect(await recent(), ['q/a', 'p/a', 'p/b']);
    expect((await store.recent(8))[1].title, 'new');
    expect(await recent(2), ['q/a', 'p/a']);
  });

  test('every field of a track comes back', () async {
    const full = Track(
      ref: TrackRef(pluginId: 'p', trackId: 'x?p=2'),
      title: 'T',
      author: 'A',
      duration: Duration(milliseconds: 61500),
      coverUrl: 'https://img.example.com/s',
      coverLargeUrl: 'https://img.example.com/l',
      playCount: 9000000000,
      partCount: 3,
      url: 'https://example.com/x',
    );
    await store.record(full, at);
    expect((await store.recent(1)).single, full);
    final row = await database.select(database.playHistoryEntries).getSingle();
    expect(row.playedAt, at.millisecondsSinceEpoch);
  });

  test('the order does not depend on the clock', () async {
    await store.record(track('a'), at);
    await store.record(track('b'), at.subtract(const Duration(days: 1)));
    expect(await recent(), ['p/b', 'p/a']);
  });

  test('only the newest rows are kept, also after clearing', () async {
    for (var i = 1; i <= 7; i++) {
      await store.record(track('$i'), at);
    }
    expect(await ids(), [3, 4, 5, 6, 7]);
    await store.clear();
    expect(await recent(), isEmpty);
    await store.record(track('again'), at);
    expect(await ids(), [8]);
  });

  test('finding the latest play of every track only reads the index, and '
      'dropping old rows does not scan the table', () async {
    Future<String> plan(String sql) async => [
      for (final row
          in await database.customSelect('EXPLAIN QUERY PLAN $sql').get())
        row.read<String>('detail'),
    ].join('\n');
    expect(
      await plan(
        'SELECT MAX(id) FROM play_history_entries GROUP BY plugin_id, track_id',
      ),
      contains('USING COVERING INDEX play_history_track'),
    );
    expect(
      await plan('DELETE FROM play_history_entries WHERE id <= 5'),
      contains('USING INTEGER PRIMARY KEY'),
    );
  });

  for (final (column, sql) in [
    ('duration_ms', "'long'"),
    ('duration_ms', '-1'),
    ('cover_url', "''"),
    ('cover_large_url', "x'00ff'"),
    ('play_count', "'many'"),
    ('play_count', '-5'),
    ('part_count', '1.5'),
    ('part_count', '0'),
    ('url', "x'00ff'"),
    ('url', "''"),
  ]) {
    test('a row whose $column is $sql is still read, without it', () async {
      const full = Track(
        ref: TrackRef(pluginId: 'p', trackId: 'x'),
        title: 'T',
        author: 'A',
        duration: Duration(seconds: 1),
        coverUrl: 'https://img.example.com/s',
        coverLargeUrl: 'https://img.example.com/l',
        playCount: 1,
        partCount: 1,
        url: 'https://example.com/x',
      );
      await store.record(track('other'), at);
      await store.record(full, at);
      await database.customStatement(
        "UPDATE play_history_entries SET $column = $sql WHERE track_id = 'x'",
      );

      final read = await store.recent(8);
      expect([for (final t in read) t.ref.trackId], ['x', 'other']);
      Object? unless(String name, Object? value) =>
          name == column ? null : value;
      final x = read.first;
      expect(
        [
          x.duration,
          x.coverUrl,
          x.coverLargeUrl,
          x.playCount,
          x.partCount,
          x.url,
        ],
        [
          unless('duration_ms', full.duration),
          unless('cover_url', full.coverUrl),
          unless('cover_large_url', full.coverLargeUrl),
          unless('play_count', full.playCount),
          unless('part_count', full.partCount),
          unless('url', full.url),
        ],
      );
    });
  }
}
