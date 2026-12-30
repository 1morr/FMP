import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show RequestOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_http.dart';
import '../support/fjs.dart';

/// netease 插件提交的打包產物在真的引擎裡跑，網路換成手寫的假回應（零聯網）。
/// 錄下來的真實回應由 `plugin_contract_test.dart` 重播，加密在
/// `netease_crypto_test.dart`。
void main() {
  late Directory logDir;
  late Log log;
  late PluginHost host;
  late FakeHttp http;
  late FakeResponse Function(RequestOptions request) respond;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_netease_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    http = FakeHttp((request) => respond(request));
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: File('plugins/netease/manifest.json').readAsStringSync(),
          code: File('plugins/netease/dist/plugin.js').readAsStringSync(),
        ),
      ],
      log: log,
      httpAdapter: http,
    );
  });
  tearDown(() async {
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  Plugin netease() => host.plugins.single;
  TrackRef id(String trackId) =>
      TrackRef(pluginId: 'netease', trackId: trackId);

  Map<String, Object?> song(
    int id, {
    Object? name = '歌名',
    Object? dt = 239560,
    Object? fee = 8,
    Object? picUrl = 'http://p2.music.126.net/abc==/1.jpg',
    Object? publishTime = 1126108800000,
  }) => {
    'id': id,
    'name': name,
    'ar': [
      {'name': '歌手甲'},
      {'name': '歌手乙'},
    ],
    'al': {'name': '專輯', 'picUrl': picUrl},
    'dt': dt,
    'fee': fee,
    'publishTime': publishTime,
  };

  FakeResponse found(List<Object?> songs, {Object? total}) =>
      FakeResponse.json({
        'code': 200,
        'result': {'songs': songs, 'songCount': total ?? songs.length},
      });

  test('the manifest declares its hosts and its mark', () {
    final manifest = netease().manifest;
    expect(manifest.capabilities, {
      PluginCapability.search,
      PluginCapability.resolveStream,
      PluginCapability.trackInfo,
      PluginCapability.charts,
      PluginCapability.recommendedPlaylists,
      PluginCapability.readPlaylist,
    });
    // 沒登入時推薦的歌單幾乎都播不了；讀一張歌單不用登入。
    expect(manifest.needsLogin, {PluginCapability.recommendedPlaylists});
    expect(manifest.domains, ['music.163.com', 'interface3.music.163.com']);
    expect(manifest.mediaDomains.patterns, ['*.music.126.net']);
    expect(manifest.searchSorts, isEmpty);
    expect(manifest.mark!.short, '網易雲');
    // 根目錄 DESIGN.md 的音源色。
    expect(manifest.mark!.color, 0xFFD8402F);
    expect(
      [for (final c in manifest.charts) (c.id, c.title('zh-TW'))],
      [('hot', '熱歌榜'), ('rising', '飆升榜'), ('new', '新歌榜')],
    );
    expect(manifest.charts.first.title('zh-CN'), '热歌榜');
    expect(manifest.charts.first.title('en'), 'Hot songs chart');
  });

  group('search', () {
    test('turns songs into tracks with https square covers', () async {
      respond = (_) => found([song(139774)]);
      expect((await netease().search('晴天')).tracks, const [
        Track(
          ref: TrackRef(pluginId: 'netease', trackId: '139774'),
          title: '歌名',
          author: '歌手甲, 歌手乙',
          duration: Duration(milliseconds: 239560),
          coverUrl: 'https://p2.music.126.net/abc==/1.jpg?param=160y160',
          coverLargeUrl: 'https://p2.music.126.net/abc==/1.jpg?param=720y720',
          url: 'https://music.163.com/song?id=139774',
        ),
      ]);
    });

    test('posts the query as a form, page by page', () async {
      respond = (_) => found([song(1)], total: 41);
      expect((await netease().search('a&b 晴天')).isEnd, isFalse);
      expect((await netease().search('a&b 晴天', page: 2)).isEnd, isFalse);
      expect((await netease().search('a&b 晴天', page: 3)).isEnd, isTrue);

      final request = http.requests.first;
      expect(request.method, 'POST');
      expect('${request.uri}', 'https://music.163.com/api/cloudsearch/pc');
      expect(
        request.headers['content-type'],
        'application/x-www-form-urlencoded',
      );
      expect(
        [for (final body in http.bodies) Uri.splitQueryString(body)],
        [
          for (final offset in ['0', '20', '40'])
            {
              's': 'a&b 晴天',
              'type': '1',
              'limit': '20',
              'offset': offset,
              'total': 'true',
            },
        ],
      );
    });

    test('no results, or no total, is the last page', () async {
      respond = (_) => FakeResponse.json({
        'code': 200,
        'result': {'songCount': 0},
      });
      final none = await netease().search('x');
      expect(none.tracks, isEmpty);
      expect(none.isEnd, isTrue);

      respond = (_) => found([song(1)], total: '?');
      expect((await netease().search('x')).isEnd, isTrue);
    });

    test('leaves out what a song does not have', () async {
      respond = (_) => found([song(1, dt: 0, picUrl: null)]);
      final track = (await netease().search('x')).tracks.single;
      expect(track.duration, isNull);
      expect(track.coverUrl, isNull);
      expect(track.coverLargeUrl, isNull);
    });

    test('a song without a name is a ParseFailure', () async {
      respond = (_) => found([song(1, name: null)]);
      await expectLater(netease().search('x'), throwsA(isA<ParseFailure>()));
    });
  });

  group('failed answers', () {
    for (final (name, response, matcher) in [
      ('HTTP 460', const FakeResponse(460), isA<RateLimited>()),
      ('HTTP 429', const FakeResponse(429), isA<RateLimited>()),
      ('HTTP 502', const FakeResponse(502), isA<NetworkError>()),
      (
        'code -460',
        FakeResponse.json({'code': -460, 'message': 'Cheating'}),
        isA<RateLimited>(),
      ),
      ('code -462', FakeResponse.json({'code': -462}), isA<RateLimited>()),
      ('code 301', FakeResponse.json({'code': 301}), isA<LoginRequired>()),
      ('code 400', FakeResponse.json({'code': 400}), isA<ParseFailure>()),
      ('a page', const FakeResponse(200, '<html>'), isA<ParseFailure>()),
    ]) {
      test('$name fails once, without a retry', () async {
        respond = (_) => response;
        await expectLater(netease().search('x'), throwsA(matcher));
        expect(http.requests, hasLength(1));
      });
    }
  });

  group('charts', () {
    test('asks for the hot songs with their details, in order', () async {
      respond = (_) => FakeResponse.json({
        'code': 200,
        'playlist': {
          'tracks': [for (var i = 1; i <= 12; i++) song(i)],
        },
      });
      final tracks = await netease().charts('hot', limit: 10);
      expect(
        [for (final t in tracks) t.ref.trackId],
        [for (var i = 1; i <= 10; i++) '$i'],
      );
      expect(
        '${http.requests.single.uri}',
        'https://music.163.com/api/v6/playlist/detail',
      );
      expect(http.bodies.single, 'id=3778678&n=10&s=0');
    });

    test('says which songs cannot be played now, and why', () async {
      respond = (_) => FakeResponse.json({
        'code': 200,
        'playlist': {
          'tracks': [
            song(1, fee: 8),
            song(2, fee: 1),
            song(3, fee: 4),
            song(4, fee: 0),
            song(5, fee: 8),
          ],
        },
        'privileges': [
          {'id': 5, 'pl': 0},
          {'id': 1, 'pl': 320000},
          for (final id in [2, 3, 4]) {'id': id, 'pl': 0},
        ],
      });
      final tracks = await netease().charts('hot', limit: 100);
      expect(
        [for (final t in tracks) t.access],
        [
          null,
          TrackAccess.membership,
          TrackAccess.purchase,
          TrackAccess.unavailable,
          TrackAccess.unavailable,
        ],
      );
    });

    test('every declared chart is its own playlist', () async {
      respond = (_) => FakeResponse.json({
        'code': 200,
        'playlist': {
          'tracks': [song(1)],
        },
      });
      final plugin = netease();
      for (final chart in plugin.manifest.charts) {
        await plugin.charts(chart.id, limit: 100);
      }
      expect(http.bodies, [
        'id=3778678&n=100&s=0',
        'id=19723756&n=100&s=0',
        'id=3779629&n=100&s=0',
      ]);
    });
  });

  group('trackInfo', () {
    FakeResponse detail(Map<String, Object?> song) => FakeResponse.json({
      'code': 200,
      'songs': [song],
      'privileges': <Object>[],
    });

    test('gives the album and the release time, and nothing else', () async {
      respond = (_) => detail(song(139774));
      final info = await netease().trackInfo(id('139774'));
      expect(info.album, '專輯');
      expect(info.publishedAt, DateTime.utc(2005, 9, 7, 16));
      expect(info.playCount, isNull);
      expect(info.likeCount, isNull);
      expect(info.commentCount, isNull);
      expect(info.description, isNull);
      expect(Uri.splitQueryString(http.bodies.single), {
        'c': '[{"id":139774}]',
      });
    });

    test('an unknown release time (0) is left out', () async {
      respond = (_) => detail(song(1, publishTime: 0));
      expect((await netease().trackInfo(id('1'))).publishedAt, isNull);
    });

    test('a song that is not there is NotFound', () async {
      respond = (_) => FakeResponse.json({'code': 200, 'songs': <Object>[]});
      await expectLater(netease().trackInfo(id('1')), throwsA(isA<NotFound>()));
    });
  });

  group('resolveStream', () {
    const signed =
        'http://m1.music.126.net/20261230070000/0123456789abcdef/jd-musicrep-ts/'
        'aa/bb/cc/file.mp3?vuutv=SECRETSIGNATURE&cdntag=SECRETTAG';

    /// 匿名拿得到的歌（2026-12-30 實測的形狀）。
    Map<String, Object?> playable({
      String url = signed,
      Object? type = 'mp3',
      Object? expi = 1200,
      Object? freeTrialInfo,
    }) => {
      'url': url,
      'br': 320000,
      'code': 200,
      'expi': expi,
      'type': type,
      'fee': 8,
      'flag': 6,
      'freeTrialInfo': freeTrialInfo,
    };

    /// 匿名拿不到的歌：會員歌也是 `fee` 0（2026-12-30 實測的形狀）。
    Map<String, Object?> refused({int flag = 4, int code = 404}) => {
      'url': null,
      'br': 0,
      'code': code,
      'expi': 1200,
      'type': null,
      'fee': 0,
      'flag': flag,
      'freeTrialInfo': null,
    };

    void answer(
      Map<String, Object?> stream, {
      Object? fee = 8,
      bool toast = false,
      bool gone = false,
    }) {
      respond = (request) => FakeResponse.json(
        request.uri.path.startsWith('/eapi/')
            ? {
                'code': 200,
                'data': [stream],
              }
            : {
                'code': 200,
                'songs': [if (!gone) song(1, fee: fee)],
                'privileges': [
                  if (!gone) {'id': 1, 'fee': 0, 'st': -100, 'toast': toast},
                ],
              },
      );
    }

    test('gives the https url, when it expires, and what it is', () async {
      answer(playable());
      final before = DateTime.now().toUtc();
      final stream = await netease().resolveStream(id('139774'));
      final after = DateTime.now().toUtc();

      expect('${stream.url}', signed.replaceFirst('http:', 'https:'));
      expect(stream.codec, 'mp3');
      expect(stream.bitrate, 320000);
      expect(stream.headers, {
        'Referer': 'https://music.163.com/',
        'User-Agent': startsWith('Mozilla/5.0 '),
      });
      const life = Duration(seconds: 1200);
      // 引擎的時鐘只到毫秒。
      const slack = Duration(milliseconds: 1);
      expect(
        stream.expiresAt!.isBefore(before.add(life).subtract(slack)),
        isFalse,
      );
      expect(stream.expiresAt!.isAfter(after.add(life)), isFalse);
      expect(
        '${http.requests.single.uri}',
        'https://interface3.music.163.com/eapi/song/enhance/player/url/v1',
      );
      expect(http.bodies.single, matches(RegExp(r'^params=[0-9A-F]+$')));
    });

    test('does not guess the expiry or a format it does not know', () async {
      answer(playable(type: 'xyz', expi: 0));
      final stream = await netease().resolveStream(id('1'));
      expect(stream.expiresAt, isNull);
      expect(stream.codec, isNull);
    });

    test('a host outside music.126.net is not played', () async {
      answer(playable(url: 'http://cdn.example.com/a/file.mp3'));
      await expectLater(
        netease().resolveStream(id('1')),
        throwsA(isA<Unsupported>()),
      );
    });

    test('a trial clip is not passed off as the whole song', () async {
      answer(playable(freeTrialInfo: {'start': 0, 'end': 30}), fee: 1);
      await expectLater(
        netease().resolveStream(id('1')),
        throwsA(const Unavailable(UnavailableReason.trialOnly)),
      );
    });

    for (final (name, stream, fee, toast, error) in [
      (
        'a members-only song',
        refused(),
        1,
        false,
        const Unavailable(UnavailableReason.membershipRequired),
      ),
      (
        'a song sold with its album',
        refused(),
        4,
        false,
        const Unavailable(UnavailableReason.trialOnly),
      ),
      (
        'a song without the rights to play it',
        refused(flag: 256),
        0,
        false,
        const Unavailable(UnavailableReason.other),
      ),
      (
        'a song blocked in this region, members-only or not',
        refused(),
        1,
        true,
        const Unavailable(UnavailableReason.region),
      ),
      (
        'a code it has not seen',
        refused(code: 500),
        8,
        false,
        const Unavailable(UnavailableReason.other),
      ),
      (
        'any other song without a url',
        refused(),
        8,
        false,
        const LoginRequired(),
      ),
    ]) {
      test('$name says why', () async {
        answer(stream, fee: fee, toast: toast);
        await expectLater(
          netease().resolveStream(id('1')),
          throwsA(error is LoginRequired ? isA<LoginRequired>() : error),
        );
        expect(http.requests, hasLength(2));
      });
    }

    test('a song that is gone is NotFound', () async {
      answer(refused(), gone: true);
      await expectLater(
        netease().resolveStream(id('1')),
        throwsA(isA<NotFound>()),
      );
    });

    test('an id that is not a song id asks nothing', () async {
      respond = (_) => const FakeResponse(500);
      for (final bad in ['', '0', 'BV1xx411c7mD', '12a', '-1', '1]']) {
        await expectLater(
          netease().resolveStream(id(bad)),
          throwsA(isA<NotFound>()),
          reason: bad,
        );
      }
      expect(http.requests, isEmpty);
    });

    test('the log never shows the signature', () async {
      log.warning('media $signed failed');
      await log.close();
      final text = File('${logDir.path}/${Log.fileName}').readAsStringSync();
      expect(text, contains('m1.music.126.net/***'));
      expect(text, isNot(contains('0123456789abcdef')));
      expect(text, isNot(contains('SECRET')));
    });
  });

  group('readPlaylist', () {
    const playlist = RemotePlaylistRef(pluginId: 'netease', playlistId: '7');

    /// 有 1 到 [count] 號歌的歌單；[gone] 是下架的。
    void playlistOf(int count, {Set<int> gone = const {}}) {
      respond = (request) {
        if (request.uri.path == '/api/v6/playlist/detail') {
          return FakeResponse.json({
            'code': 200,
            'playlist': {
              'id': 7,
              'name': '歌單',
              'coverImgUrl': 'http://p1.music.126.net/abc==/1.jpg',
              'creator': {'nickname': '建立者'},
              'trackCount': count,
              'playCount': 2.009359E+7,
              'trackIds': [
                for (var i = 1; i <= count; i++) {'id': i},
              ],
            },
          });
        }
        final ids = [
          for (final song in jsonDecode(
            Uri.splitQueryString(http.bodies.last)['c']!,
          ) as List)
            (song as Map)['id'] as int,
        ];
        final left = ids.where((id) => !gone.contains(id));
        return left.isEmpty
            ? FakeResponse.json({'code': 404})
            : FakeResponse.json({
                'code': 200,
                // 順序不能靠回應。
                'songs': [for (final id in left.toList().reversed) song(id)],
              });
      };
    }

    test('asks for the songs by id, page by page, in order, and says how '
        'many are gone', () async {
      playlistOf(450, gone: {3, 4});
      final first = await netease().readPlaylist(playlist);
      expect(first.playlist!.title, '歌單');
      expect(first.playlist!.author, '建立者');
      expect(first.playlist!.trackCount, 450);
      expect(first.playlist!.playCount, 20093590);
      expect(first.tracks.take(3).map((t) => t.ref.trackId), ['1', '2', '5']);
      expect(first.tracks, hasLength(198));
      expect(first.unavailableCount, 2);

      final second = await netease().readPlaylist(
        playlist,
        pageToken: first.nextPageToken,
      );
      expect(second.tracks.first.ref.trackId, '201');
      final third = await netease().readPlaylist(
        playlist,
        pageToken: second.nextPageToken,
      );
      expect(third.tracks, hasLength(50));
      expect(third.nextPageToken, isNull);
      expect(http.requests, hasLength(4));
    });

    test(
      'songs that need membership or purchase say so, others say nothing',
      () async {
        playlistOf(4);
        const fees = {1: 8, 2: 1, 3: 4, 4: 0};
        final answer = respond;
        respond = (request) => request.uri.path == '/api/v3/song/detail'
            ? FakeResponse.json({
                'code': 200,
                'songs': [
                  for (final MapEntry(:key, :value) in fees.entries)
                    song(key, fee: value),
                ],
              })
            : answer(request);
        final page = await netease().readPlaylist(playlist);
        expect(page.tracks.map((t) => t.access), [
          null,
          TrackAccess.membership,
          TrackAccess.purchase,
          null,
        ]);
      },
    );

    test('whether a song can be heard now is what the source says, not what it '
        'charges', () async {
      playlistOf(7);
      // fee、現在的身分播得了的位元率；2026-12-31 匿名實測到的組合，與登入後的會員。
      const songs = {
        1: (8, 320000),
        2: (8, 0),
        3: (0, 0),
        4: (1, 0),
        5: (4, 0),
        6: (1, 320000),
        7: (8, null),
      };
      final answer = respond;
      respond = (request) => request.uri.path == '/api/v3/song/detail'
          ? FakeResponse.json({
              'code': 200,
              'songs': [
                for (final MapEntry(:key, :value) in songs.entries)
                  song(key, fee: value.$1),
              ],
              'privileges': [
                for (final MapEntry(:key, :value)
                    in songs.entries.toList().reversed)
                  {'id': key, 'pl': ?value.$2},
              ],
            })
          : answer(request);
      final page = await netease().readPlaylist(playlist);
      expect(page.tracks.map((t) => t.access), [
        null,
        TrackAccess.unavailable,
        TrackAccess.unavailable,
        TrackAccess.membership,
        TrackAccess.purchase,
        null,
        null,
      ]);
      expect(http.requests, hasLength(2));
    });

    test(
      'a page of songs that are all gone is not a missing playlist',
      () async {
        playlistOf(2, gone: {1, 2});
        final page = await netease().readPlaylist(playlist);
        expect(page.tracks, isEmpty);
        expect(page.unavailableCount, 2);
      },
    );

    test('a page token still works after the engine restarted', () async {
      playlistOf(201);
      final page = await netease().readPlaylist(playlist, pageToken: '200');
      expect(page.tracks.single.ref.trackId, '201');
      expect(page.playlist, isNull);
    });

    test('a playlist that does not exist is not found', () async {
      respond = (_) => FakeResponse.json({'code': 404, 'message': '歌单不存在'});
      await expectLater(
        netease().readPlaylist(playlist),
        throwsA(isA<NotFound>()),
      );
    });

    test('being rate limited half way says so', () async {
      playlistOf(201);
      final first = await netease().readPlaylist(playlist);
      respond = (_) => const FakeResponse(429);
      await expectLater(
        netease().readPlaylist(playlist, pageToken: first.nextPageToken),
        throwsA(isA<RateLimited>()),
      );
    });
  });
}
