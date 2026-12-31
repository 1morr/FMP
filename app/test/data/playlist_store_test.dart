import 'dart:io';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/list_play_store.dart';
import 'package:fmp/data/playlist_store.dart';
import 'package:fmp/data/sort_keys.dart';
import 'package:fmp/domain/played_list.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';

/// 使用者的歌單存進資料庫（票 064）。每個動作做完都關掉、重開同一個檔再看。
void main() {
  late Directory dir;
  late AppDatabase database;
  late PlaylistStore store;
  final at = DateTime(2026, 12, 31, 9);

  AppDatabase open() =>
      AppDatabase(NativeDatabase(File('${dir.path}/fmp.sqlite')));
  setUp(() {
    dir = Directory.systemTemp.createTempSync('fmp_playlists_');
    database = open();
    store = PlaylistStore(database);
  });
  tearDown(() async {
    await database.close();
    dir.deleteSync(recursive: true);
  });
  Future<void> restart() async {
    await database.close();
    database = open();
    store = PlaylistStore(database);
  }

  Track track(String id, {String plugin = 'p', String? title}) => Track(
    ref: TrackRef(pluginId: plugin, trackId: id),
    title: title ?? id,
    author: 'A',
    coverUrl: 'https://img.example.com/$id',
  );
  TrackRef ref(String id) => track(id).ref;
  List<Track> tracks(String ids) => [for (final id in ids.split('')) track(id)];
  List<TrackRef> refs(String ids) => [for (final t in tracks(ids)) t.ref];

  Future<String> songs(LocalPlaylistRef playlist) async {
    await restart();
    return [for (final t in await store.tracks(playlist)) t.ref.trackId].join();
  }

  Future<List<String>> names() async {
    await restart();
    return [for (final p in await store.all()) p.name];
  }

  Future<LocalPlaylistRef> listOf(String ids, [String name = 'L']) async {
    final playlist = await store.create(name, at);
    await store.add(playlist, tracks(ids), at);
    return playlist;
  }

  /// 每首的排序鍵：看哪幾列寫過。
  Future<Map<String, int>> keys() async => {
    for (final row in await database.select(database.playlistTracks).get())
      row.trackId: row.sortKey,
  };

  test('playlists come newest first with their count and the cover of the '
      'first song', () async {
    await listOf('ab', 'old');
    await store.create('empty', at);
    await restart();

    final [empty, old] = await store.all();
    expect((empty.name, empty.trackCount, empty.coverUrl), ('empty', 0, null));
    expect((old.name, old.trackCount), ('old', 2));
    expect(old.coverUrl, 'https://img.example.com/a');
    expect((old.createdAt, old.usedAt), (at, at));

    await store.moveTracks(old.ref, [ref('b')]);
    expect((await store.all()).last.coverUrl, 'https://img.example.com/b');
  });

  test('every field of a song comes back', () async {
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
    final playlist = await store.create('L', at);
    await store.add(playlist, [full], at);
    await restart();
    expect(await store.tracks(playlist), [full]);
  });

  test('adding puts new songs last and never twice, also within one '
      'batch', () async {
    final playlist = await listOf('abc');
    final later = at.add(const Duration(hours: 1));

    final result = await store.add(playlist, tracks('dbedc'), later);
    expect(result.added, refs('de'));
    expect(result.alreadyThere, 3);
    expect(await songs(playlist), 'abcde');

    // 同一個曲目 id、別的音源是另一首。
    await store.add(playlist, [track('a', plugin: 'q')], later);
    expect(await songs(playlist), 'abcdea');

    final again = await store.add(playlist, tracks('a'), later);
    expect(again.added, isEmpty);
    expect(again.alreadyThere, 1);
    final [list] = await store.all();
    expect((list.createdAt, list.usedAt), (at, later));
  });

  test('the database itself refuses the same song twice in a playlist, and '
      'songs of no playlist', () async {
    final playlist = await listOf('a');
    Future<void> insert(int id) => database.customStatement(
      "INSERT INTO playlist_tracks (plugin_id, track_id, title, author, "
      "playlist_id, sort_key, added_at) VALUES ('p', 'a', 't', 'x', $id, 9, 1)",
    );
    await expectLater(insert(playlist.id), throwsA(isA<SqliteException>()));
    await expectLater(insert(99), throwsA(isA<SqliteException>()));
  });

  test('moving songs writes only the moved rows', () async {
    final playlist = await listOf('abcdef');
    final before = await keys();

    await store.moveTracks(playlist, refs('e'), after: ref('a'));
    expect(await songs(playlist), 'aebcdf');
    final after = await keys();
    expect(
      {
        for (final id in before.keys)
          if (before[id] != after[id]) id,
      },
      {'e'},
    );

    await store.moveTracks(playlist, refs('f'));
    expect(await songs(playlist), 'faebcd');
    await store.moveTracks(playlist, refs('af'), after: ref('d'));
    expect(await songs(playlist), 'ebcdaf');
    // 選了好幾首一起搬，照給的順序放。
    await store.moveTracks(playlist, refs('fb'), after: ref('c'));
    expect(await songs(playlist), 'ecfbda');
  });

  test('moving next to itself, a missing song or after a missing song '
      'changes nothing', () async {
    final playlist = await listOf('abc');
    await store.moveTracks(playlist, refs('b'), after: ref('b'));
    await store.moveTracks(playlist, refs('x'), after: ref('a'));
    await store.moveTracks(playlist, refs('a'), after: ref('x'));
    expect(await songs(playlist), 'abc');
  });

  test('moving into the same gap over and over keeps the order', () async {
    final playlist = await listOf('abcd');
    // 每次都塞進 a 後面：約 20 次就沒有空隙，要重新編號。
    var expected = 'abcd';
    for (var i = 0; i < 100; i++) {
      final last = expected[3];
      await store.moveTracks(playlist, refs(last), after: ref('a'));
      expected = 'a$last${expected.substring(1, 3)}';
      expect(
        [for (final t in await store.tracks(playlist)) t.ref.trackId].join(),
        expected,
        reason: 'move $i',
      );
    }
    expect((await keys()).values.toSet(), hasLength(4));
  });

  test('removed songs can be put back where they were', () async {
    final playlist = await listOf('abcde');
    final removed = await store.remove(playlist, refs('dbx'));
    expect(removed.length, 2);
    expect(await songs(playlist), 'ace');

    await store.putBack(removed);
    expect(await songs(playlist), 'abcde');
  });

  test('putting back leaves a song that was added again alone', () async {
    final playlist = await listOf('abc');
    final removed = await store.remove(playlist, refs('ab'));
    await store.add(playlist, [track('a', title: 'new')], at);
    await store.putBack(removed);
    expect(await songs(playlist), 'bca');
    expect((await store.tracks(playlist)).last.title, 'new');
  });

  test('songs go back beside their old neighbours, whatever happened '
      'since', () async {
    // 移到同一個位置：b 原本的鍵現在是 d 的。
    var playlist = await listOf('abcd');
    var removed = await store.remove(playlist, refs('b'));
    await store.moveTracks(playlist, refs('d'), after: ref('a'));
    await store.putBack(removed);
    expect(await songs(playlist), 'abdc');

    // 後面又加了歌：不會和它們交錯。
    playlist = await listOf('abc');
    removed = await store.remove(playlist, refs('bc'));
    await store.add(playlist, tracks('xy'), at);
    await store.putBack(removed);
    expect(await songs(playlist), 'abcxy');

    // 最前面的，前面沒有鄰居。
    playlist = await listOf('abcd');
    removed = await store.remove(playlist, refs('ab'));
    await store.moveTracks(playlist, refs('d'));
    await store.putBack(removed);
    expect(await songs(playlist), 'dabc');

    // 分開的好幾首，前面的鄰居也被移除過。
    playlist = await listOf('abcdef');
    removed = await store.remove(playlist, refs('bd'));
    await store.remove(playlist, refs('c'));
    await store.putBack(removed);
    expect(await songs(playlist), 'abdef');

    // 原本的歌都不在了。
    playlist = await listOf('ab');
    removed = await store.remove(playlist, refs('ab'));
    await store.add(playlist, tracks('x'), at);
    await store.putBack(removed);
    expect((await songs(playlist)).split('').toSet(), {'a', 'b', 'x'});
  });

  test('a song goes back to its place after the playlist was '
      'renumbered', () async {
    const ids = 'abcdefghijklmnopqrstuvwxyz';
    final playlist = await listOf(ids);
    await store.remove(playlist, refs('abcde'));
    final removed = await store.remove(playlist, refs('k'));
    for (var i = 0; i < 30; i++) {
      await store.moveTracks(
        playlist,
        refs(i.isEven ? 'z' : 'y'),
        after: ref('f'),
      );
    }
    await store.putBack(removed);
    expect(await songs(playlist), 'fyzghijklmnopqrstuvwx');
  });

  test('putting back into a full gap renumbers and keeps the order', () async {
    final playlist = await listOf('abc');
    final removed = await store.remove(playlist, refs('b'));
    await database.customStatement(
      "UPDATE playlist_tracks SET sort_key = 5 WHERE track_id = 'a'",
    );
    await database.customStatement(
      "UPDATE playlist_tracks SET sort_key = 6 WHERE track_id = 'c'",
    );
    await store.putBack(removed);
    expect(await songs(playlist), 'abc');
  });

  test('random adds, moves, removes and undos match a plain list', () async {
    for (final seed in [1, 2, 3]) {
      final random = Random(seed);
      final playlist = await store.create('L', at);
      var model = <String>[];
      var next = 0;
      for (var step = 0; step < 200; step++) {
        final some = [
          for (final id in model)
            if (random.nextInt(4) == 0) id,
        ];
        switch (random.nextInt(4)) {
          case 0:
            final ids = [for (var i = 0; i < 3; i++) '${next++}'];
            await store.add(playlist, [for (final id in ids) track(id)], at);
            model.addAll(ids);
          case 1:
            some.shuffle(random);
            final rest = [
              for (final id in model)
                if (!some.contains(id)) id,
            ];
            final place = random.nextInt(rest.length + 1);
            await store.moveTracks(playlist, [
              for (final id in some) ref(id),
            ], after: place == 0 ? null : ref(rest[place - 1]));
            model = rest..insertAll(place, some);
          case 2:
            await store.remove(playlist, [for (final id in some) ref(id)]);
            model.removeWhere(some.contains);
          default:
            // 移除後馬上復原，什麼都沒變。
            await store.putBack(
              await store.remove(playlist, [for (final id in some) ref(id)]),
            );
        }
        expect(
          [for (final t in await store.tracks(playlist)) t.ref.trackId],
          model,
          reason: 'seed $seed, step $step',
        );
      }
    }
  });

  test('removing and putting back everything of 1,000 songs', () async {
    final playlist = await store.create('L', at);
    final many = [for (var i = 0; i < 1000; i++) track('$i')];
    await store.add(playlist, many, at);
    final before = await keys();
    await store.putBack(
      await store.remove(playlist, [for (final t in many) t.ref]),
    );
    expect(await store.tracks(playlist), many);
    expect(await keys(), before);
  });

  test('renaming and moving playlists', () async {
    final a = await store.create('a', at);
    final b = await store.create('b', at);
    final c = await store.create('c', at);
    expect(await names(), ['c', 'b', 'a']);
    await store.move(a);
    expect(await names(), ['a', 'c', 'b']);
    await store.move(c, after: b);
    expect(await names(), ['a', 'b', 'c']);
    await store.rename(b, 'renamed');
    expect(await names(), ['a', 'renamed', 'c']);
  });

  test('deleting a playlist takes its songs and play count, nothing '
      'else', () async {
    final plays = ListPlayStore(database);
    final gone = await listOf('ab', 'gone');
    final kept = await listOf('bc', 'kept');
    for (final list in [gone, kept]) {
      await plays.record(PlayedList(list: list, title: 'T', lastPlayedAt: at));
    }
    await store.delete(gone);

    expect(await names(), ['kept']);
    expect(await store.tracks(gone), isEmpty);
    expect(await songs(kept), 'bc');
    expect(
      [for (final p in await ListPlayStore(database).load()) p.list],
      [kept],
    );
    // 之後建的不會拿到同一個 id。
    expect(await store.create('next', at), isNot(gone));
  });

  test('changing a deleted playlist says it is gone and writes '
      'nothing', () async {
    final playlist = await listOf('ab');
    final removed = await store.remove(playlist, refs('a'));
    await store.delete(playlist);

    final gone = throwsA(isA<PlaylistGone>());
    await expectLater(store.add(playlist, tracks('c'), at), gone);
    await expectLater(store.rename(playlist, 'x'), gone);
    await expectLater(store.putBack(removed), gone);
    expect(await database.select(database.playlistTracks).get(), isEmpty);
  });

  test('which playlists have every one of these songs', () async {
    final ab = await listOf('ab');
    final b = await listOf('b');
    expect(await store.containing(refs('b')), {ab, b});
    expect(await store.containing(refs('ab')), {ab});
    expect(await store.containing(refs('x')), isEmpty);
    expect(await store.containing(const []), isEmpty);
  });

  test('a song whose optional fields are damaged is still there', () async {
    final playlist = await listOf('abc');
    await database.customStatement(
      "UPDATE playlist_tracks SET cover_url = x'00', play_count = 'x' "
      "WHERE track_id = 'b'",
    );
    final read = await store.tracks(playlist);
    expect([for (final t in read) t.ref.trackId], ['a', 'b', 'c']);
    expect((read[1].coverUrl, read[1].playCount), (null, null));
  });

  test('1,000 songs: written once, read in order, one row for a '
      'move', () async {
    final playlist = await store.create('L', at);
    final many = [for (var i = 0; i < 1000; i++) track('$i')];
    final write = Stopwatch()..start();
    await store.add(playlist, many, at);
    write.stop();
    final read = Stopwatch()..start();
    expect(await store.tracks(playlist), many);
    read.stop();
    final move = Stopwatch()..start();
    await store.moveTracks(playlist, [ref('999')], after: ref('0'));
    move.stop();
    // ignore: avoid_print, 證據用；時間不拿來判定
    print(
      '1,000 songs: write ${write.elapsedMilliseconds} ms, '
      'read ${read.elapsedMilliseconds} ms, '
      'move ${move.elapsedMilliseconds} ms',
    );
    expect((await store.tracks(playlist))[1].ref, ref('999'));

    final plan = [
      for (final row
          in await database
              .customSelect(
                'EXPLAIN QUERY PLAN SELECT * FROM playlist_tracks '
                'WHERE playlist_id = 1 ORDER BY sort_key, rowid',
              )
              .get())
        row.read<String>('detail'),
    ];
    expect(plan.single, contains('playlist_tracks_order'));
  });

  test('sort keys leave room on both sides and say when there is none', () {
    expect(sortKeysBetween(null, null, 2), [0, sortKeyStep]);
    expect(sortKeysBetween(null, 0, 2), [-2 * sortKeyStep, -sortKeyStep]);
    expect(sortKeysBetween(5, null, 1), [5 + sortKeyStep]);
    expect(sortKeysBetween(0, 3, 2), [1, 2]);
    expect(sortKeysBetween(0, 2, 2), isNull);
    expect(sortKeysBetween(4, 4, 1), isNull);
  });
}
