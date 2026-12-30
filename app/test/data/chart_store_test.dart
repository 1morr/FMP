import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/data/chart_store.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';

void main() {
  late AppDatabase database;
  late ChartStore store;
  final at = DateTime(2026, 12, 31, 9);

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    store = ChartStore(database);
  });
  tearDown(() => database.close());

  const top = (pluginId: 'p', chartId: 'top');
  const fresh = (pluginId: 'p', chartId: 'new');
  Track track(String id, {TrackAccess? access}) => Track(
    ref: TrackRef(pluginId: 'p', trackId: id),
    title: 'T $id',
    author: 'A',
    access: access,
  );
  Chart chart(List<Track> tracks) => Chart(tracks: tracks, fetchedAt: at);
  Future<List<String>?> ids(ChartRef ref) async =>
      (await store.load())[ref]?.tracks.map((t) => t.ref.trackId).toList();

  test('two charts of one source are kept apart; saving one leaves the '
      'other', () async {
    await store.save(top, chart([track('a'), track('b')]));
    await store.save(fresh, chart([track('b'), track('c')]));
    await store.save(top, chart([track('d')]));

    expect(await ids(top), ['d']);
    expect(await ids(fresh), ['b', 'c']);
    expect((await store.load())[top]!.fetchedAt, at);
  });

  test('a chart saved before what cannot be played was recorded is outdated, '
      'until it is saved again', () async {
    await store.save(top, chart([track('a'), track('b')]));
    await store.save(fresh, chart([track('c')]));
    expect((await store.load()).values.map((c) => c.outdated), [false, false]);

    await database.customStatement(
      "UPDATE chart_entries SET access = NULL WHERE chart_id = 'top'",
    );
    final old = await store.load();
    expect(old[top]!.outdated, isTrue);
    expect(old[top]!.fetchedAt, at);
    expect(old[fresh]!.outdated, isFalse);

    await store.save(top, chart([track('a')]));
    expect((await store.load())[top]!.outdated, isFalse);
  });

  test('why a song cannot be played comes back; an unknown reason is not '
      'known', () async {
    await store.save(
      top,
      chart([
        track('a'),
        for (final access in TrackAccess.values)
          track(access.name, access: access),
      ]),
    );
    await database.customStatement(
      "UPDATE chart_entries SET access = 'later' WHERE track_id = 'purchase'",
    );
    expect(
      [for (final t in (await store.load())[top]!.tracks) t.access],
      [
        null,
        for (final access in TrackAccess.values)
          access == TrackAccess.purchase ? null : access,
      ],
    );
  });
}
