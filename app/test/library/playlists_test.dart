import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/library_view.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/library/playlist_sort.dart';
import 'package:fmp/library/playlists.dart';

/// 自己的歌單的狀態（票 064）：每個動作寫進資料庫，畫面跟著變，重開 App 還在。
void main() {
  late AppDatabase database;
  late Directory dir;
  late Log log;

  // 沒有資料庫時歌單用記憶體裡的另一個。
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    dir = Directory.systemTemp.createTempSync('fmp_playlists_');
    log = await Log.open(dir, minimumLevel: LogLevel.debug);
  });
  tearDown(() async {
    await database.close();
    await log.close();
    dir.deleteSync(recursive: true);
  });

  /// 開一次 App；同一個資料庫再叫一次就是重開。
  ProviderContainer open({
    bool withDatabase = true,
    Map<String, String> settings = const {},
  }) {
    var now = DateTime(2026, 12, 31, 9);
    final c = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        if (withDatabase) appDatabaseProvider.overrideWithValue(database),
        savedSettingsProvider.overrideWithValue(settings),
        playlistsClockProvider.overrideWithValue(
          () => now = now.add(const Duration(minutes: 1)),
        ),
      ],
    );
    addTearDown(c.dispose);
    c
      ..listen(playlistsProvider, (_, _) {})
      ..listen(sortedPlaylistsProvider, (_, _) {});
    return c;
  }

  Track song(int i, {String source = 'p'}) => Track(
    ref: TrackRef(pluginId: source, trackId: '$i'),
    title: 'Song $i',
    author: 'A',
    coverUrl: 'https://example.com/$i.jpg',
  );
  List<String> names(ProviderContainer c) => [
    for (final p in c.read(sortedPlaylistsProvider)!) p.name,
  ];
  List<String> titles(ProviderContainer c, LocalPlaylistRef playlist) => [
    for (final t in c.read(playlistTracksProvider(playlist))!) t.title,
  ];
  Future<void> read() => Future<void>.delayed(const Duration(milliseconds: 50));

  test('edits are there after a restart, cover and sources included', () async {
    final first = open();
    final playlists = first.read(playlistsProvider.notifier);
    final a = await playlists.create('A');
    final b = await playlists.create('B');
    await playlists.add(a, [song(1), song(2, source: 'q'), song(3)]);
    await playlists.moveTracks(a, [song(3).ref]);
    await playlists.rename(b, 'B2');
    await playlists.move(a);

    final again = open();
    await read();
    expect(names(again), ['A', 'B2']);
    final shown = again.read(playlistsProvider)!.first;
    expect(shown.coverUrl, song(3).coverUrl);
    expect(shown.sources, {'p', 'q'});
    again.listen(playlistTracksProvider(a), (_, _) {});
    await read();
    expect(titles(again, a), ['Song 3', 'Song 1', 'Song 2']);
  });

  test('an open playlist shows a move or a removal before it is saved, and '
      'undo puts the song back', () async {
    final c = open();
    final playlists = c.read(playlistsProvider.notifier);
    final a = await playlists.create('A');
    await playlists.add(a, [song(1), song(2), song(3)]);
    c.listen(playlistTracksProvider(a), (_, _) {});
    await read();

    final moving = playlists.moveTracks(a, [song(1).ref], after: song(2).ref);
    expect(titles(c, a), ['Song 2', 'Song 1', 'Song 3']);
    await moving;
    final removing = playlists.remove(a, [song(1).ref]);
    expect(titles(c, a), ['Song 2', 'Song 3']);
    final removed = await removing;
    await playlists.putBack(removed);
    expect(titles(c, a), ['Song 2', 'Song 1', 'Song 3']);
  });

  test('deleting one also forgets its plays and its order', () async {
    final c = open();
    final playlists = c.read(playlistsProvider.notifier);
    final a = await playlists.create('A');
    c.listen(listPlaysProvider, (_, _) {});
    await read();
    c.read(listPlaysProvider.notifier).record(a, title: 'A');
    await c
        .read(playlistSortsProvider.notifier)
        .choose(a.sortKey, PlaylistSort.title);
    await playlists.delete(a);
    await read();
    expect(c.read(playlistsProvider), isEmpty);
    expect(c.read(listPlaysProvider), isEmpty);
    expect(
      c.read(playlistSortsProvider)[a.sortKey] ?? PlaylistSort.own,
      PlaylistSort.own,
    );
    await expectLater(
      playlists.add(a, [song(1)]),
      throwsA(isA<PlaylistGone>()),
    );
  });

  test('what cannot be saved goes back to what is stored, and is logged '
      'without the name', () async {
    final c = open();
    final playlists = c.read(playlistsProvider.notifier);
    final a = await playlists.create('A secret name');
    await playlists.add(a, [song(1), song(2)]);
    c.listen(playlistTracksProvider(a), (_, _) {});
    await read();
    await database.customStatement(
      'CREATE TRIGGER no_moves BEFORE UPDATE ON playlist_tracks '
      "BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    await expectLater(
      playlists.moveTracks(a, [song(2).ref]),
      throwsA(anything),
    );
    expect(titles(c, a), ['Song 1', 'Song 2']);
    await log.close();
    final written = dir
        .listSync()
        .whereType<File>()
        .map((f) => f.readAsStringSync())
        .join();
    expect(written, contains('Saving the playlists failed'));
    expect(written, isNot(contains('secret')));
  });

  test(
    'without a database playlists still work until the app closes',
    () async {
      final c = open(withDatabase: false);
      final playlists = c.read(playlistsProvider.notifier);
      final a = await playlists.create('A');
      expect((await playlists.add(a, [song(1), song(1)])).added, hasLength(1));
      expect(names(c), ['A']);
    },
  );

  test(
    'the sort and both layouts are kept; recent puts played ones first',
    () async {
      final first = open();
      final playlists = first.read(playlistsProvider.notifier);
      for (final name in ['b', 'C', 'a']) {
        await playlists.create(name);
      }
      expect(names(first), ['a', 'C', 'b']);
      await first.read(librarySortProvider.notifier).set(LibrarySort.name);
      await first
          .read(libraryLayoutProvider(true).notifier)
          .set(LibraryLayout.wall);
      expect(names(first), ['a', 'b', 'C']);

      final again = open(settings: await SettingsStore(database).load());
      await read();
      again.listen(librarySortProvider, (_, _) {});
      expect(names(again), ['a', 'b', 'C']);
      expect(again.read(libraryLayoutProvider(true)), LibraryLayout.wall);
      expect(again.read(libraryLayoutProvider(false)), LibraryLayout.wall);
      again.listen(listPlaysProvider, (_, _) {});
      await read();
      final b = again.read(playlistsProvider)!.last;
      again.read(listPlaysProvider.notifier).record(b.ref, title: 'b');
      await again.read(librarySortProvider.notifier).set(LibrarySort.recent);
      expect(names(again), ['b', 'a', 'C']);
    },
  );

  test('a name is one line of at most 80', () {
    expect(playlistNameOf('  a \n b  '), 'a b');
    expect(playlistNameOf('   '), '');
    expect(playlistNameOf('夜' * 100), '夜' * playlistNameLength);
  });
}
