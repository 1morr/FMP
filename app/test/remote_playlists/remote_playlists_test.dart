import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';

import '../support/fake_http.dart';
import '../support/fjs.dart';

/// 推薦歌單、讀歌單與它們的快取。插件是寫在這裡的小插件，跑在真的引擎裡；資料庫
/// 在記憶體，同一個資料庫開新的 container 就是重開 App；時鐘是假的。
void main() {
  late Directory logDir;
  late Log log;
  late AppDatabase database;
  late DateTime now;

  /// 要了哪些網址，例如 `/one/list`、`/one/read/p?from=2`。
  late List<String> asked;
  late Map<String, FutureOr<FakeResponse> Function()> respond;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_playlists_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    database = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 30, 9);
    asked = [];
    respond = {};
  });
  tearDown(() async {
    await database.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  String plugin(String id) =>
      '''
    async function get(path) {
      const res = await host.http.request({ url: 'https://api.example.com/$id' + path });
      if (res.status === 503) throw new PluginError('network', 'offline');
      if (res.status === 429) throw new PluginError('rate_limited', 'busy');
      return JSON.parse(res.body);
    }
    export const recommendedPlaylists = () => get('/list');
    export const readPlaylist = ({ playlistId, pageToken }) =>
      get('/read/' + playlistId + (pageToken ? '?from=' + pageToken : ''));
  ''';

  /// [needLogin] 的推薦歌單要登入才給，[signedIn] 是登入了的；登入狀態可以中途換。
  ProviderContainer open(
    List<String> ids, {
    Set<String> needLogin = const {},
    Set<String> Function()? signedIn,
  }) {
    final host = PluginHost(
      bundles: [
        for (final id in ids)
          PluginBundle(
            manifest: jsonEncode({
              'id': id,
              'name': id,
              'version': '1.0.0',
              'capabilities': ['recommendedPlaylists', 'readPlaylist'],
              if (needLogin.contains(id))
                'needsLogin': ['recommendedPlaylists'],
              'domains': ['api.example.com'],
            }),
            code: plugin(id),
          ),
      ],
      log: log,
      httpAdapter: FakeHttp((request) {
        final path =
            request.uri.path +
            (request.uri.hasQuery ? '?${request.uri.query}' : '');
        asked.add(path);
        return respond[path]?.call() ?? const FakeResponse(503);
      }),
    );
    addTearDown(host.close);
    final container = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => host),
        appDatabaseProvider.overrideWithValue(database),
        remotePlaylistsClockProvider.overrideWithValue(() => now),
        if (signedIn != null)
          signedInSourcesProvider.overrideWith((_) => signedIn()),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  FakeResponse list(List<String> ids) => FakeResponse.json({
    'playlists': [
      for (final id in ids) {'id': id, 'title': 'Playlist $id'},
    ],
  });

  /// 從第 [from] 首起的一頁；[total] 給了才是第一頁。
  FakeResponse page(
    String id, {
    required int from,
    required int count,
    int? total,
    int unavailable = 0,
    String? next,
  }) => FakeResponse.json({
    if (total != null)
      'playlist': {'id': id, 'title': 'Playlist $id', 'trackCount': total},
    'tracks': [
      for (var i = from; i < from + count; i++)
        {'id': 't$i', 'title': 'Track $i', 'author': 'A'},
    ],
    'unavailableCount': unavailable,
    'nextPageToken': ?next,
  });

  Future<RecommendationsState> show(ProviderContainer c) async {
    c.listen(recommendationsProvider, (_, _) {});
    await c.read(recommendationsProvider.notifier).refreshStale();
    return c.read(recommendationsProvider);
  }

  List<String> titles(RecommendationsState s) => [
    for (final p in s.interleaved) p.ref.playlistId,
  ];

  const p = RemotePlaylistRef(pluginId: 'one', playlistId: 'p');

  RemotePlaylistReader openPlaylist(
    ProviderContainer c, [
    RemotePlaylistRef ref = p,
  ]) {
    c.listen(remotePlaylistProvider(ref), (_, _) {});
    return c.read(remotePlaylistProvider(ref).notifier);
  }

  /// 等正在讀的讀完。
  Future<RemotePlaylistState> settled(
    ProviderContainer c, [
    RemotePlaylistRef ref = p,
  ]) async {
    while (c.read(remotePlaylistProvider(ref)).loading) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    // 讀完之後還要存檔。
    await c.read(remotePlaylistProvider(ref).notifier).readMore();
    return c.read(remotePlaylistProvider(ref));
  }

  String logged() => [
    for (final f in logDir.listSync().whereType<File>()) f.readAsStringSync(),
  ].join();

  group('recommended playlists', () {
    test(
      'are interleaved, saved, and not fetched again within a day',
      () async {
        respond['/one/list'] = () => list(['a', 'b', 'c']);
        respond['/two/list'] = () => list(['x']);
        expect(titles(await show(open(['one', 'two']))), ['a', 'x', 'b', 'c']);

        now = now.add(const Duration(hours: 23));
        asked.clear();
        expect(titles(await show(open(['one', 'two']))), ['a', 'x', 'b', 'c']);
        expect(asked, isEmpty);

        now = now.add(const Duration(hours: 2));
        respond['/one/list'] = () => list(['d']);
        expect(titles(await show(open(['one', 'two']))), ['d', 'x']);
      },
    );

    test(
      'one source failing leaves the other, and the saved ones stay',
      () async {
        respond['/one/list'] = () => list(['a']);
        final first = await show(open(['one', 'two']));
        expect(titles(first), ['a']);
        expect(first.sources[1].error, isA<NetworkError>());

        now = now.add(const Duration(days: 2));
        respond.clear();
        final offline = await show(open(['one', 'two']));
        expect(titles(offline), ['a']);
        expect(offline.sources[0].error, isA<NetworkError>());
      },
    );

    test('never loaded and offline is nothing to show', () async {
      expect((await show(open(['one']))).interleaved, isEmpty);
    });

    test('a rate limited source is left alone for half an hour, reading '
        'included, unless the user asks', () async {
      respond['/one/list'] = () => const FakeResponse(429);
      respond['/two/list'] = () => list(['x']);
      final c = open(['one', 'two']);
      expect((await show(c)).sources[0].error, isA<RateLimited>());
      expect(asked, unorderedEquals(['/one/list', '/two/list']));

      asked.clear();
      now = now.add(const Duration(minutes: 29));
      await show(c);
      openPlaylist(c);
      expect((await settled(c)).error, isA<RateLimited>());
      expect(asked, isEmpty);

      respond['/one/list'] = () => list(['a']);
      await c.read(recommendationsProvider.notifier).refresh(only: 'one');
      expect(asked, ['/one/list']);
      expect(titles(c.read(recommendationsProvider)), ['a', 'x']);
    });

    test('after half an hour a rate limited source is asked again', () async {
      respond['/one/list'] = () => const FakeResponse(429);
      final c = open(['one']);
      await show(c);
      respond['/one/list'] = () => list(['a']);
      now = now.add(const Duration(minutes: 31));
      expect(titles(await show(c)), ['a']);
    });

    group('a source whose recommendations need a login', () {
      setUp(() {
        respond['/one/list'] = () => list(['a', 'b']);
        respond['/two/list'] = () => list(['x', 'y']);
      });

      test('is not asked and not shown without one', () async {
        final c = open(['one', 'two'], needLogin: {'one'});
        expect(titles(await show(c)), ['x', 'y']);
        await c.read(recommendationsProvider.notifier).refresh();
        await c.read(recommendationsProvider.notifier).refresh(only: 'one');
        now = now.add(const Duration(days: 2));
        final state = await show(c);
        expect(titles(state), ['x', 'y']);
        expect(state.sources.map((s) => s.manifest.id), ['two']);
        expect(asked.toSet(), {'/two/list'});
      });

      test('what was saved while signed in stays hidden once signed out, and a '
          'playlist of it still opens', () async {
        await show(open(['one', 'two']));
        asked.clear();
        final c = open(['one', 'two'], needLogin: {'one'});
        expect(titles(await show(c)), ['x', 'y']);
        expect(asked, isEmpty);

        respond['/one/read/p'] = () => page('p', from: 0, count: 2, total: 2);
        openPlaylist(c);
        expect((await settled(c)).tracks, hasLength(2));
      });

      test('is asked as soon as there is one, and gone when it ends', () async {
        var signedIn = <String>{};
        final c = open(
          ['one', 'two'],
          needLogin: {'one'},
          signedIn: () => signedIn,
        );
        await show(c);
        asked.clear();
        signedIn = {'one'};
        c.invalidate(signedInSourcesProvider);
        expect(titles(await show(c)), ['a', 'x', 'b', 'y']);
        expect(asked, ['/one/list']);

        signedIn = {};
        c.invalidate(signedInSourcesProvider);
        expect(titles(await show(c)), ['x', 'y']);
        expect(asked, ['/one/list']);
      });
    });

    test('a cache that cannot be read is no cache', () async {
      respond['/one/list'] = () => list(['a']);
      await show(open(['one']));
      await database.customStatement('DROP TABLE recommendation_entries');
      asked.clear();
      expect(titles(await show(open(['one']))), ['a']);
      expect(asked, ['/one/list']);
      expect(logged(), isNot(contains('Playlist a')));
    });

    test('an empty answer counts as a failure: the old ones stay, it is '
        'logged, and the next visit asks again', () async {
      respond['/one/list'] = () => list(['a']);
      await show(open(['one']));
      now = now.add(const Duration(hours: 25));
      respond['/one/list'] = () => list([]);
      final c = open(['one']);
      final empty = await show(c);
      expect(titles(empty), ['a']);
      expect(empty.sources[0].error, isA<ParseFailure>());

      asked.clear();
      respond['/one/list'] = () => list(['b']);
      expect(titles(await show(c)), ['b']);
      expect(asked, ['/one/list']);
      await log.close();
      expect(logged(), contains('no playlists'));
    });
  });

  group('reading a playlist', () {
    void threePages() {
      respond['/one/read/p'] = () =>
          page('p', from: 0, count: 2, total: 6, next: 'SECRET2');
      respond['/one/read/p?from=SECRET2'] = () =>
          page('p', from: 2, count: 1, unavailable: 1, next: 'SECRET3');
      respond['/one/read/p?from=SECRET3'] = () => page('p', from: 4, count: 2);
    }

    test(
      'opens with one page, reads on when asked, and then is saved',
      () async {
        threePages();
        final c = open(['one']);
        final reader = openPlaylist(c);
        var state = await _once(c, p);
        expect(state.tracks, hasLength(2));
        expect(state.playlist!.trackCount, 6);
        expect(state.atEnd, isFalse);
        expect(asked, hasLength(1));

        // 同時要兩次只讀一頁。
        await Future.wait([reader.readMore(), reader.readMore()]);
        expect(asked, hasLength(2));
        await reader.readMore();
        state = c.read(remotePlaylistProvider(p));
        expect(state.tracks.map((t) => t.title), [
          'Track 0',
          'Track 1',
          'Track 2',
          'Track 4',
          'Track 5',
        ]);
        expect(state.unavailableCount, 1);
        expect(state.atEnd, isTrue);
        expect(state.countMismatch, isFalse);
        await reader.readMore();
        expect(asked, hasLength(3));

        asked.clear();
        respond.clear();
        final again = open(['one']);
        openPlaylist(again);
        final saved = await settled(again);
        expect(saved.tracks, state.tracks);
        expect(saved.unavailableCount, 1);
        expect(saved.atEnd, isTrue);
        expect(asked, isEmpty);
      },
    );

    test('a page that fails keeps what was read and can be retried', () async {
      threePages();
      respond['/one/read/p?from=SECRET2'] = () => const FakeResponse(503);
      final c = open(['one']);
      final reader = openPlaylist(c);
      await _once(c, p);
      await reader.readMore();
      var state = c.read(remotePlaylistProvider(p));
      expect(state.error, isA<NetworkError>());
      expect(state.tracks, hasLength(2));
      expect(state.atEnd, isFalse);

      threePages();
      await reader.readMore();
      state = c.read(remotePlaylistProvider(p));
      expect(state.error, isNull);
      expect(state.tracks, hasLength(3));
    });

    test('a playlist not read to its end is not saved', () async {
      threePages();
      final c = open(['one']);
      openPlaylist(c);
      await _once(c, p);
      respond.clear();
      final again = open(['one']);
      openPlaylist(again);
      final state = await _once(again, p);
      expect(state.tracks, isEmpty);
      expect(state.error, isA<NetworkError>());
    });

    test('tracks missing without a word are marked and logged', () async {
      respond['/one/read/p'] = () => page('p', from: 0, count: 2, total: 5);
      final c = open(['one']);
      openPlaylist(c);
      expect((await settled(c)).countMismatch, isTrue);
      await log.close();
      expect(logged(), contains('the source says 5'));
    });

    test('a source that repeats its token or gives nothing ends', () async {
      respond['/one/read/p'] = () =>
          page('p', from: 0, count: 1, total: 9, next: 'x');
      respond['/one/read/p?from=x'] = () =>
          page('p', from: 1, count: 1, next: 'x');
      final c = open(['one']);
      final reader = openPlaylist(c);
      await _once(c, p);
      await reader.readMore();
      final state = c.read(remotePlaylistProvider(p));
      expect(state.atEnd, isTrue);
      expect(state.countMismatch, isTrue);
    });

    test(
      'a day old one shows at once and is replaced when all is read',
      () async {
        respond['/one/read/p'] = () => page('p', from: 0, count: 2, total: 2);
        final first = open(['one']);
        openPlaylist(first);
        await settled(first);

        now = now.add(const Duration(hours: 25));
        threePages();
        final seen = <int>[];
        final c = open(['one']);
        c.listen(
          remotePlaylistProvider(p),
          (_, s) => seen.add(s.tracks.length),
        );
        final state = await settled(c);
        expect(state.tracks, hasLength(5));
        expect(seen.toSet(), {2, 5});
        expect(state.fetchedAt, now);
      },
    );

    test('a day old one stays when it cannot be read again', () async {
      respond['/one/read/p'] = () => page('p', from: 0, count: 2, total: 2);
      final first = open(['one']);
      openPlaylist(first);
      await settled(first);

      now = now.add(const Duration(hours: 25));
      threePages();
      respond['/one/read/p?from=SECRET3'] = () => const FakeResponse(503);
      final c = open(['one']);
      openPlaylist(c);
      final state = await settled(c);
      expect(state.tracks, hasLength(2));
      expect(state.atEnd, isTrue);
      expect(state.error, isA<NetworkError>());
    });

    /// 一直給下一頁的音源；要了 1,000 次還沒停就斷線，測試才會結束。
    void endless(String Function(int n) token, {int count = 1}) {
      FakeResponse answer() => asked.length > 1000
          ? const FakeResponse(503)
          : page(
              'p',
              from: asked.length * count,
              count: count,
              total: asked.last.contains('?') ? null : 6,
              next: token(asked.length),
            );
      respond = _Always(answer);
    }

    for (final (what, token, pages) in [
      ('a new token every time', (int n) => 't$n', 200),
      ('two tokens in turn', (int n) => n.isEven ? 'x' : 'y', 3),
    ]) {
      test('$what: reading on stops, marked incomplete, and is '
          'remembered after a restart', () async {
        endless(token);
        final c = open(['one']);
        final reader = openPlaylist(c);
        var state = await _once(c, p);
        while (!state.atEnd && state.error == null) {
          await reader.readMore();
          state = c.read(remotePlaylistProvider(p));
        }
        expect(state.error, isNull);
        expect(state.isIncomplete, isTrue);
        expect(asked, hasLength(pages));

        final again = open(['one']);
        openPlaylist(again);
        final saved = await settled(again);
        expect(saved.tracks, state.tracks);
        expect(saved.isIncomplete, isTrue);
        expect(asked, hasLength(pages));
        await log.close();
        expect(logged(), contains('stopped reading'));
      });

      test('$what: reading again in the background stops, keeps the old one, '
          'and does not start over at the next visit', () async {
        respond['/one/read/p'] = () => page('p', from: 0, count: 2, total: 2);
        final first = open(['one']);
        openPlaylist(first);
        await settled(first);

        now = now.add(const Duration(hours: 25));
        asked.clear();
        endless(token);
        final c = open(['one']);
        final subscription = c.listen(remotePlaylistProvider(p), (_, _) {});
        final state = await settled(c);
        expect(state.tracks, hasLength(2));
        expect(state.error, isA<ParseFailure>());
        expect(asked, hasLength(pages));

        subscription.close();
        await Future<void>.delayed(Duration.zero);
        final again = open(['one']);
        openPlaylist(again);
        expect((await settled(again)).tracks, hasLength(2));
        expect(asked, hasLength(pages));
      });
    }

    test('a list of 5,000 is read whole', () async {
      respond = _Always(() {
        final n = asked.length;
        return page(
          'p',
          from: (n - 1) * 100,
          count: 100,
          total: n == 1 ? 5000 : null,
          next: n < 50 ? 't$n' : null,
        );
      });
      final c = open(['one']);
      final reader = openPlaylist(c);
      var state = await _once(c, p);
      while (!state.atEnd && state.error == null) {
        await reader.readMore();
        state = c.read(remotePlaylistProvider(p));
      }
      expect(state.tracks, hasLength(5000));
      expect(state.isIncomplete, isFalse);
    });

    test('reading stops at 10,000 tracks', () async {
      endless((n) => 't$n', count: 500);
      final c = open(['one']);
      final reader = openPlaylist(c);
      var state = await _once(c, p);
      while (!state.atEnd && state.error == null) {
        await reader.readMore();
        state = c.read(remotePlaylistProvider(p));
      }
      expect(state.tracks, hasLength(10000));
    });

    test('opening and closing it quickly asks once', () async {
      final answer = Completer<FakeResponse>();
      respond['/one/read/p'] = () => answer.future;
      final c = open(['one']);
      for (var i = 0; i < 5; i++) {
        final subscription = c.listen(remotePlaylistProvider(p), (_, _) {});
        await Future<void>.delayed(const Duration(milliseconds: 20));
        subscription.close();
        await Future<void>.delayed(Duration.zero);
      }
      openPlaylist(c);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      answer.complete(page('p', from: 0, count: 2, total: 2));
      expect((await settled(c)).tracks, hasLength(2));
      expect(asked, hasLength(1));
    });

    test('saving clears tracks whose playlist is gone', () async {
      respond['/one/read/p'] = () => page('p', from: 0, count: 2, total: 2);
      final c = open(['one']);
      openPlaylist(c);
      await settled(c);
      await database.customStatement('DELETE FROM cached_playlists');
      const q = RemotePlaylistRef(pluginId: 'one', playlistId: 'q');
      respond['/one/read/q'] = () => page('q', from: 0, count: 1, total: 1);
      openPlaylist(c, q);
      await settled(c, q);
      final left = await database.select(database.cachedPlaylistTracks).get();
      expect(left.map((t) => t.playlistId), ['q']);
    });

    test('a saved one that lost tracks is read again', () async {
      respond['/one/read/p'] = () => page('p', from: 0, count: 2, total: 2);
      final first = open(['one']);
      openPlaylist(first);
      await settled(first);
      await database.customStatement(
        'DELETE FROM cached_playlist_tracks WHERE position = 1',
      );
      asked.clear();
      final c = open(['one']);
      openPlaylist(c);
      expect((await settled(c)).tracks, hasLength(2));
      expect(asked, ['/one/read/p']);
    });

    test('what needs membership is saved; a cache from before that is read '
        'as unknown', () async {
      respond['/one/read/p'] = () => FakeResponse.json({
        'playlist': {'id': 'p', 'title': 'P', 'trackCount': 2},
        'tracks': [
          {'id': 'a', 'title': 'a', 'author': '', 'access': 'membership'},
          {'id': 'b', 'title': 'b', 'author': ''},
        ],
      });
      final first = open(['one']);
      openPlaylist(first);
      await settled(first);
      final again = open(['one']);
      openPlaylist(again);
      expect((await settled(again)).tracks.map((t) => t.access), [
        TrackAccess.membership,
        null,
      ]);

      await database.customStatement(
        'ALTER TABLE cached_playlist_tracks DROP COLUMN access',
      );
      asked.clear();
      final old = open(['one']);
      openPlaylist(old);
      final state = await settled(old);
      expect(state.tracks.map((t) => (t.title, t.access)), [
        ('a', null),
        ('b', null),
      ]);
      expect(asked, isEmpty);
    });

    test('access belongs to who is asking: reading again replaces every saved '
        'level', () async {
      void answers(Map<String, String?> access) =>
          respond['/one/read/p'] = () => FakeResponse.json({
            'playlist': {'id': 'p', 'title': 'P', 'trackCount': access.length},
            'tracks': [
              for (final MapEntry(:key, :value) in access.entries)
                {'id': key, 'title': key, 'author': '', 'access': ?value},
            ],
          });
      answers({'a': 'membership', 'b': 'unavailable', 'c': null});
      final before = open(['one']);
      openPlaylist(before);
      expect((await settled(before)).tracks.map((t) => t.access), [
        TrackAccess.membership,
        TrackAccess.unavailable,
        null,
      ]);

      // 登入成會員之後，登入那張票要叫的就是 refresh。
      answers({'a': null, 'b': null, 'c': null});
      await before.read(remotePlaylistProvider(p).notifier).refresh();
      expect(
        before.read(remotePlaylistProvider(p)).tracks.map((t) => t.access),
        [null, null, null],
      );
      asked.clear();
      final after = open(['one']);
      openPlaylist(after);
      expect((await settled(after)).tracks.map((t) => t.access), [
        null,
        null,
        null,
      ]);
      expect(asked, isEmpty);
    });

    test('keeps the twenty opened last', () async {
      final c = open(['one']);
      RemotePlaylistRef at(int i) =>
          RemotePlaylistRef(pluginId: 'one', playlistId: 'p$i');
      Future<void> visit(ProviderContainer c, int i) async {
        now = now.add(const Duration(minutes: 1));
        openPlaylist(c, at(i));
        await settled(c, at(i));
      }

      for (var i = 0; i < 20; i++) {
        respond['/one/read/p$i'] = () =>
            page('p$i', from: 0, count: 1, total: 1);
        await visit(c, i);
      }
      // 重開 App 再看一次第 0 張，它就不是最舊的。
      final again = open(['one']);
      await visit(again, 0);
      respond['/one/read/p20'] = () => page('p20', from: 0, count: 1, total: 1);
      await visit(again, 20);

      final kept = await database
          .customSelect('SELECT playlist_id FROM cached_playlists')
          .get();
      final ids = {for (final row in kept) row.read<String>('playlist_id')};
      expect(ids, hasLength(20));
      expect(ids, containsAll(['p0', 'p20']));
      expect(ids, isNot(contains('p1')));
      final tracks = await database
          .customSelect(
            'SELECT DISTINCT playlist_id FROM cached_playlist_tracks',
          )
          .get();
      expect(tracks, hasLength(20));
    });
  });
}

/// 等這一次讀完，不多要一頁。
Future<RemotePlaylistState> _once(
  ProviderContainer c,
  RemotePlaylistRef ref,
) async {
  while (c.read(remotePlaylistProvider(ref)).loading) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  return c.read(remotePlaylistProvider(ref));
}

/// 不管要什麼都回同一個來源的答案。
class _Always extends MapBase<String, FutureOr<FakeResponse> Function()> {
  _Always(this._answer);

  final FakeResponse Function() _answer;

  @override
  FutureOr<FakeResponse> Function() operator [](Object? key) => _answer;
  @override
  void operator []=(String key, FutureOr<FakeResponse> Function() value) =>
      throw UnsupportedError('fixed');
  @override
  void clear() {}
  @override
  Iterable<String> get keys => const [];
  @override
  FutureOr<FakeResponse> Function()? remove(Object? key) => null;
}
