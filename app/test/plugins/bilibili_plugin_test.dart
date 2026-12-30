import 'dart:io';

import 'package:dio/dio.dart' show DioException;
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_http.dart';
import '../support/fjs.dart';

/// bilibili 插件提交的打包產物（`app/plugins/bilibili/dist/plugin.js`）在
/// 真的引擎裡跑，網路換成手寫的假回應（零聯網），測錯誤代碼與轉換的細節。
/// 錄下來的真實回應由 `plugin_contract_test.dart` 重播。
void main() {
  late Directory logDir;
  late Log log;
  late PluginHost host;
  late FakeHttp http;
  late FakeResponse Function(Uri url) respond;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_bilibili_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    http = FakeHttp((request) => respond(request.uri));
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: File('plugins/bilibili/manifest.json').readAsStringSync(),
          code: File('plugins/bilibili/dist/plugin.js').readAsStringSync(),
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

  Plugin bilibili() => host.plugins.single;
  TrackRef bv(String trackId) =>
      TrackRef(pluginId: 'bilibili', trackId: trackId);

  Map<String, Object?> ok(Object? data) => {
    'code': 0,
    'message': '0',
    'data': data,
  };

  test('the manifest declares its capabilities on the API host', () {
    expect(bilibili().manifest.id, 'bilibili');
    expect(bilibili().manifest.capabilities, {
      PluginCapability.search,
      PluginCapability.resolveStream,
      PluginCapability.listParts,
      PluginCapability.trackInfo,
      PluginCapability.charts,
    });
    expect(bilibili().manifest.allowsHost('api.bilibili.com'), isTrue);
  });

  test('the manifest declares the source mark in the source colour', () {
    final mark = bilibili().manifest.mark!;
    expect(mark.short, 'B站');
    // 設計稿的 --src-bilibili（`docs/design/DESIGN.md`〈音源色由插件宣告〉）。
    expect(mark.color, 0xFFFB7299);
    expect(mark.paths, isNotEmpty);
  });

  test('search turns video results into tracks with 160 square cover thumbnails and 720 square large covers', () async {
    respond = (_) => FakeResponse.json(
      ok({
        'result': [
          {
            'type': 'video',
            'bvid': 'BV1xx411c7mD',
            'title': '<em class="keyword">晴天</em> 翻唱 &amp; 練習 &quot;1&quot;',
            'author': '某 UP 主',
            'duration': '4:05',
            'pic': '//i0.hdslb.com/bfs/archive/a.jpg',
          },
          {
            'type': 'video',
            'bvid': 'BV1yy411c7mE',
            'title': '長影片',
            'author': '另一位',
            'duration': '1:02:03',
            'pic': 'http://i1.hdslb.com/bfs/archive/b.jpg',
          },
          {
            'type': 'video',
            'bvid': 'BV1zz411c7mF',
            'title': '時長不明',
            'author': '第三位',
            'duration': '',
          },
        ],
      }),
    );

    expect((await bilibili().search('晴天 翻唱')).tracks, const [
      Track(
        ref: TrackRef(pluginId: 'bilibili', trackId: 'BV1xx411c7mD'),
        title: '晴天 翻唱 & 練習 "1"',
        author: '某 UP 主',
        duration: Duration(minutes: 4, seconds: 5),
        coverUrl: 'https://i0.hdslb.com/bfs/archive/a.jpg@160w_160h_1c.webp',
        coverLargeUrl:
            'https://i0.hdslb.com/bfs/archive/a.jpg@1080w_1080h_1c.webp',
        url: 'https://www.bilibili.com/video/BV1xx411c7mD',
      ),
      Track(
        ref: TrackRef(pluginId: 'bilibili', trackId: 'BV1yy411c7mE'),
        title: '長影片',
        author: '另一位',
        duration: Duration(hours: 1, minutes: 2, seconds: 3),
        coverUrl: 'https://i1.hdslb.com/bfs/archive/b.jpg@160w_160h_1c.webp',
        coverLargeUrl:
            'https://i1.hdslb.com/bfs/archive/b.jpg@1080w_1080h_1c.webp',
        url: 'https://www.bilibili.com/video/BV1yy411c7mE',
      ),
      Track(
        ref: TrackRef(pluginId: 'bilibili', trackId: 'BV1zz411c7mF'),
        title: '時長不明',
        author: '第三位',
        url: 'https://www.bilibili.com/video/BV1zz411c7mF',
      ),
    ]);
  });

  test('search asks the video search API like a browser', () async {
    respond = (_) => FakeResponse.json(ok({'result': <Object>[]}));
    await bilibili().search('晴天 翻唱');

    final request = http.requests.single;
    expect(request.uri.host, 'api.bilibili.com');
    expect(request.uri.path, '/x/web-interface/search/type');
    expect(request.uri.queryParameters, {
      'search_type': 'video',
      'order': 'totalrank',
      'page': '1',
      'keyword': '晴天 翻唱',
    });
    expect(request.headers['User-Agent'], startsWith('Mozilla/5.0'));
    expect(request.headers['Referer'], 'https://search.bilibili.com/');
    expect(request.headers['Origin'], 'https://search.bilibili.com');
    expect(
      request.headers['Cookie'],
      matches(RegExp(r'^buvid3=[0-9A-F-]+infoc;')),
    );
  });

  group('search sorting and paging', () {
    Future<Uri> searched({SearchSort? sort, int page = 1}) async {
      respond = (_) => FakeResponse.json(ok({'result': <Object>[]}));
      await bilibili().search('q', sort: sort, page: page);
      return http.requests.last.uri;
    }

    test('the manifest offers relevance first, then view count and date', () {
      expect(bilibili().manifest.searchSorts, [
        SearchSort.relevance,
        SearchSort.viewCount,
        SearchSort.date,
      ]);
    });

    for (final (sort, order) in [
      (SearchSort.relevance, 'totalrank'),
      (SearchSort.viewCount, 'click'),
      (SearchSort.date, 'pubdate'),
      (null, 'totalrank'),
    ]) {
      test('sort $sort asks for order=$order', () async {
        expect((await searched(sort: sort)).queryParameters['order'], order);
      });
    }

    test('the page number goes to the page parameter', () async {
      expect((await searched(page: 3)).queryParameters['page'], '3');
    });

    for (final (name, numPages, page, isEnd) in [
      ('before the last page', 5, 4, false),
      ('on the last page', 5, 5, true),
      ('past the last page', 5, 6, true),
      ('without numPages', null, 1, true),
    ]) {
      test('isEnd is $isEnd $name', () async {
        respond = (_) => FakeResponse.json(
          ok({
            'numPages': ?numPages,
            'result': [
              {'bvid': 'BV1xx411c7mD', 'title': 't'},
            ],
          }),
        );
        expect((await bilibili().search('q', page: page)).isEnd, isEnd);
      });
    }

    test('an empty page is the end even when numPages says more', () async {
      respond = (_) => FakeResponse.json(ok({'numPages': 9, 'result': []}));
      expect((await bilibili().search('q')).isEnd, isTrue);
    });

    test('a result carries its play count and its video page', () async {
      respond = (_) => FakeResponse.json(
        ok({
          'numPages': 2,
          'result': [
            {'bvid': 'BV1xx411c7mD', 'title': 'a', 'play': 12345},
            {'bvid': 'BV1yy411c7mE', 'title': 'b', 'play': '1.2万'},
            {'bvid': 'BV1zz411c7mF', 'title': 'c', 'play': -1},
          ],
        }),
      );
      final tracks = (await bilibili().search('q')).tracks;
      expect(tracks.map((t) => t.playCount), [12345, null, null]);
      expect(tracks.first.url, 'https://www.bilibili.com/video/BV1xx411c7mD');
      expect(tracks.last.url, 'https://www.bilibili.com/video/BV1zz411c7mF');
    });
  });

  group('search part counts', () {
    /// 搜尋回兩支影片（aid 11、22）；批次查詢 [infos] 回 `data`。
    FakeResponse Function(Uri url) searching(FakeResponse Function() infos) =>
        (url) => url.path == '/x/v3/fav/resource/infos'
        ? infos()
        : FakeResponse.json(
            ok({
              'numPages': 1,
              'result': [
                {'aid': 11, 'bvid': 'BV1xx411c7mD', 'title': 'a'},
                {'aid': 22, 'bvid': 'BV1yy411c7mE', 'title': 'b'},
              ],
            }),
          );

    FakeResponse info(List<Map<String, Object?>> data) =>
        FakeResponse.json(ok(data));

    test('one batch request per page gives each track its part count, '
        'matched by bvid', () async {
      respond = searching(
        () => info([
          // 順序和搜尋結果相反：要用 bvid 對，不是位置。
          {'bvid': 'BV1yy411c7mE', 'page': 1},
          {'bvid': 'BV1xx411c7mD', 'page': 51},
        ]),
      );

      final tracks = (await bilibili().search('q')).tracks;

      expect(tracks.map((t) => t.partCount), [51, 1]);
      final batch = http.requests.where(
        (r) => r.uri.path == '/x/v3/fav/resource/infos',
      );
      expect(batch, hasLength(1));
      expect(batch.single.uri.queryParameters, {
        'resources': '11:2,22:2',
        'platform': 'web',
      });
      expect(batch.single.headers['Referer'], 'https://www.bilibili.com/');
      expect(batch.single.headers['Origin'], 'https://www.bilibili.com');
    });

    test('a result the batch does not return, or returns a bad page '
        'count for, has none', () async {
      respond = searching(
        () => info([
          {'bvid': 'BV1yy411c7mE', 'page': 0},
        ]),
      );
      final tracks = (await bilibili().search('q')).tracks;
      expect(tracks.map((t) => t.partCount), [null, null]);
    });

    test('an empty page asks for no batch', () async {
      respond = (_) => FakeResponse.json(ok({'result': <Object>[]}));
      await bilibili().search('q');
      expect(http.requests, hasLength(1));
    });

    for (final (name, response) in [
      ('HTTP 412', const FakeResponse(412, 'banned')),
      ('HTTP 503', const FakeResponse(503, 'busy')),
      (
        'a risk-control code',
        FakeResponse.json({'code': -352, 'message': 'x'}),
      ),
      ('another API code', FakeResponse.json({'code': -400, 'message': 'x'})),
      ('a body that is not JSON', const FakeResponse(200, '<html>')),
      ('data that is not a list', FakeResponse.json(ok({'page': 3}))),
    ]) {
      test('$name on the batch still returns the results, without part '
          'counts', () async {
        respond = searching(() => response);

        final results = await bilibili().search('q');

        expect(results.tracks.map((t) => t.ref.trackId), [
          'BV1xx411c7mD',
          'BV1yy411c7mE',
        ]);
        expect(results.tracks.map((t) => t.partCount), [null, null]);
      });
    }

    test('no connection on the batch still returns the results', () async {
      respond = (url) => url.path == '/x/v3/fav/resource/infos'
          ? throw DioException.connectionError(
              requestOptions: http.requests.last,
              reason: 'offline',
            )
          : searching(() => info([]))(url);
      expect((await bilibili().search('q')).tracks, hasLength(2));
    });
  });

  test('no results is an empty list', () async {
    respond = (_) => FakeResponse.json(ok({'numResults': 0}));
    expect((await bilibili().search('zzzz')).tracks, isEmpty);
  });

  group('rate limiting becomes RateLimited', () {
    for (final code in [-352, -412, -509, -799]) {
      test('risk-control code $code', () async {
        respond = (_) => FakeResponse.json({'code': code, 'message': 'x'});
        await expectLater(bilibili().search('q'), throwsA(isA<RateLimited>()));
      });
    }
    for (final status in [412, 429]) {
      test('HTTP $status', () async {
        respond = (_) => FakeResponse(status, 'banned');
        await expectLater(bilibili().search('q'), throwsA(isA<RateLimited>()));
      });
    }
  });

  test('another API code is a ParseFailure', () async {
    respond = (_) => FakeResponse.json({'code': -400, 'message': '請求錯誤'});
    await expectLater(bilibili().search('q'), throwsA(isA<ParseFailure>()));
  });

  test('search maps the known API codes too', () async {
    respond = (_) => FakeResponse.json({'code': -10403, 'message': 'x'});
    await expectLater(
      bilibili().search('q'),
      throwsA(
        isA<Unavailable>().having(
          (e) => e.reason,
          'reason',
          UnavailableReason.region,
        ),
      ),
    );
  });

  test('a response that is not JSON is a ParseFailure', () async {
    respond = (_) => const FakeResponse(200, '<html>');
    await expectLater(bilibili().search('q'), throwsA(isA<ParseFailure>()));
  });

  test('a result without a bvid is a ParseFailure', () async {
    respond = (_) => FakeResponse.json(
      ok({
        'result': [
          {'title': 'x'},
        ],
      }),
    );
    await expectLater(bilibili().search('q'), throwsA(isA<ParseFailure>()));
  });

  test('a server error is a NetworkError', () async {
    respond = (_) => const FakeResponse(503, 'busy');
    await expectLater(bilibili().search('q'), throwsA(isA<NetworkError>()));
  });

  test('no connection is a NetworkError', () async {
    respond = (url) => throw DioException.connectionError(
      requestOptions: http.requests.last,
      reason: 'offline',
    );
    await expectLater(bilibili().search('q'), throwsA(isA<NetworkError>()));
  });
  group('listParts', () {
    const parent = Track(
      ref: TrackRef(pluginId: 'bilibili', trackId: 'BV1xx411c7mD'),
      title: '合集',
      author: 'UP 主',
      coverUrl: 'https://i0.hdslb.com/bfs/archive/a.jpg@160w_160h_1c.webp',
      coverLargeUrl:
          'https://i0.hdslb.com/bfs/archive/a.jpg@1080w_1080h_1c.webp',
      partCount: 3,
    );

    Map<String, Object?> part(int page, Object? title, Object? duration) => {
      'cid': 100 + page,
      'page': page,
      'part': title,
      'duration': duration,
    };

    test('turns each part of the video into a track, whichever part '
        'it is asked for', () async {
      respond = (_) => FakeResponse.json(
        ok([part(1, '第一段', 60), part(2, '第二段', 61.5), part(3, '', 0)]),
      );
      final other = Track(
        ref: bv('BV1xx411c7mD?p=2'),
        title: parent.title,
        author: parent.author,
        coverUrl: parent.coverUrl,
        coverLargeUrl: parent.coverLargeUrl,
      );

      final parts = await bilibili().listParts(other);

      expect(parts.map((t) => t.ref.trackId), [
        'BV1xx411c7mD',
        'BV1xx411c7mD?p=2',
        'BV1xx411c7mD?p=3',
      ]);
      expect(parts.map((t) => t.title), ['第一段', '第二段', 'P3']);
      expect(parts.map((t) => t.duration), [
        const Duration(minutes: 1),
        const Duration(seconds: 61, milliseconds: 500),
        Duration.zero,
      ]);
      expect(parts.map((t) => t.url), [
        'https://www.bilibili.com/video/BV1xx411c7mD',
        'https://www.bilibili.com/video/BV1xx411c7mD?p=2',
        'https://www.bilibili.com/video/BV1xx411c7mD?p=3',
      ]);
      expect(parts.map((t) => t.author).toSet(), {'UP 主'});
      expect(http.requests.single.uri.queryParameters, {
        'bvid': 'BV1xx411c7mD',
      });
    });

    test('lists the parts by page number, whatever order the API '
        'gives them in', () async {
      respond = (_) => FakeResponse.json(
        ok([part(3, 'c', 3), part(1, 'a', 1), part(2, 'b', 2)]),
      );
      final parts = await bilibili().listParts(parent);
      expect(parts.map((t) => t.title), ['a', 'b', 'c']);
    });

    test('a part without a usable duration has none', () async {
      respond = (_) => FakeResponse.json(
        ok([part(1, 'a', null), part(2, 'b', -5), part(3, 'c', '9')]),
      );
      final parts = await bilibili().listParts(parent);
      expect(parts.map((t) => t.duration), [null, null, null]);
    });

    test('a track id that is not a bilibili id is NotFound', () async {
      final bad = Track(ref: bv('nope'), title: 't', author: 'a');
      await expectLater(bilibili().listParts(bad), throwsA(isA<NotFound>()));
    });

    test('a pagelist that is not a list is a ParseFailure', () async {
      respond = (_) => FakeResponse.json(ok({'page': 1}));
      await expectLater(
        bilibili().listParts(parent),
        throwsA(isA<ParseFailure>()),
      );
    });

    test('HTTP 412 on pagelist is RateLimited', () async {
      respond = (_) => const FakeResponse(412, 'banned');
      await expectLater(
        bilibili().listParts(parent),
        throwsA(isA<RateLimited>()),
      );
    });
  });

  group('trackInfo', () {
    Map<String, Object?> view({
      Object? pubdate = 1698939176,
      Object? desc = '影片簡介',
      Object? stat = const {'view': 376272, 'like': 3122, 'reply': 110},
    }) => {
      'bvid': 'BV1xx411c7mD',
      'pubdate': pubdate,
      'desc': desc,
      'stat': stat,
    };

    test('gives the publish date, counts and description of the video, '
        'with no album', () async {
      respond = (_) => FakeResponse.json(ok(view()));

      final info = await bilibili().trackInfo(bv('BV1xx411c7mD'));

      expect(
        info.publishedAt,
        DateTime.fromMillisecondsSinceEpoch(1698939176000, isUtc: true),
      );
      expect(info.playCount, 376272);
      expect(info.likeCount, 3122);
      expect(info.commentCount, 110);
      expect(info.description, '影片簡介');
      expect(info.album, isNull);
      final request = http.requests.single.uri;
      expect(request.path, '/x/web-interface/wbi/view');
      expect(request.queryParameters, {'bvid': 'BV1xx411c7mD'});
    });

    test('a part asks about its whole video', () async {
      respond = (_) => FakeResponse.json(ok(view()));
      await bilibili().trackInfo(bv('BV1xx411c7mD?p=3'));
      expect(http.requests.single.uri.queryParameters, {
        'bvid': 'BV1xx411c7mD',
      });
    });

    test('fields the API does not give usably are left out', () async {
      respond = (_) => FakeResponse.json(
        ok(view(pubdate: 0, desc: '', stat: {'view': -1, 'like': '3'})),
      );

      final info = await bilibili().trackInfo(bv('BV1xx411c7mD'));

      expect(info.publishedAt, isNull);
      expect(info.playCount, isNull);
      expect(info.likeCount, isNull);
      expect(info.commentCount, isNull);
      expect(info.description, isNull);
    });

    test('a track id that is not a bilibili id is NotFound', () async {
      await expectLater(
        bilibili().trackInfo(bv('nope')),
        throwsA(isA<NotFound>()),
      );
    });

    test('a video that is gone (-404) is NotFound', () async {
      respond = (_) =>
          FakeResponse.json({'code': -404, 'message': '啥都木有', 'data': null});
      await expectLater(
        bilibili().trackInfo(bv('BV1xx411c7mD')),
        throwsA(isA<NotFound>()),
      );
    });

    test('HTTP 412 on view is RateLimited', () async {
      respond = (_) => const FakeResponse(412, 'banned');
      await expectLater(
        bilibili().trackInfo(bv('BV1xx411c7mD')),
        throwsA(isA<RateLimited>()),
      );
    });
  });

  group('charts', () {
    Map<String, Object?> video(
      String bvid, {
      Object? title = '曲名',
      Object? duration = 246,
      Object? videos = 1,
      Object? view = 947177,
      Object? pic = 'http://i1.hdslb.com/bfs/archive/abc.jpg',
    }) => {
      'bvid': bvid,
      'title': title,
      'owner': {'name': 'UP 主'},
      'duration': duration,
      'videos': videos,
      'pic': pic,
      'stat': {'view': view},
    };

    test('the manifest declares charts with a title in every language', () {
      final manifest = bilibili().manifest;
      expect(manifest.capabilities, contains(PluginCapability.charts));
      expect(
        [for (final c in manifest.charts) (c.id, c.title('zh-TW'))],
        [('music', '音樂區排行榜'), ('weekly-hot', '音樂熱榜')],
      );
      expect(manifest.charts.first.title('zh-CN'), '音乐区排行榜');
      expect(manifest.charts.first.title('en'), 'Music chart');
    });

    test('turns the music ranking into tracks in rank order', () async {
      respond = (_) => FakeResponse.json(
        ok({
          'note': '',
          'list': [
            video('BV1Z1sA6vEN6', title: '主菜單&MVP 試聽', videos: 3),
            video('BV1xx411c7mD'),
          ],
        }),
      );

      final tracks = await bilibili().charts('music', limit: 10);

      expect(tracks.map((t) => t.ref.trackId), [
        'BV1Z1sA6vEN6',
        'BV1xx411c7mD',
      ]);
      final first = tracks.first;
      expect(first.title, '主菜單&MVP 試聽');
      expect(first.author, 'UP 主');
      expect(first.duration, const Duration(seconds: 246));
      expect(first.partCount, 3);
      expect(first.playCount, 947177);
      expect(
        first.coverUrl,
        'https://i1.hdslb.com/bfs/archive/abc.jpg@160w_160h_1c.webp',
      );
      expect(
        first.coverLargeUrl,
        'https://i1.hdslb.com/bfs/archive/abc.jpg@1080w_1080h_1c.webp',
      );
      expect(first.url, 'https://www.bilibili.com/video/BV1Z1sA6vEN6');
      final request = http.requests.single.uri;
      expect(request.path, '/x/web-interface/ranking/v2');
      expect(request.queryParameters, {'rid': '1003', 'type': 'all'});
    });

    test('gives only the top limit of the hundred it gets', () async {
      respond = (_) => FakeResponse.json(
        ok({
          'list': [for (var i = 0; i < 100; i++) video('BV$i')],
        }),
      );

      final tracks = await bilibili().charts('music', limit: 10);

      expect(tracks, hasLength(10));
      expect(tracks.first.ref.trackId, 'BV0');
    });

    test('fields the API does not give usably are left out', () async {
      respond = (_) => FakeResponse.json(
        ok({
          'list': [
            video('BV1xx411c7mD', duration: 0, videos: 0, view: -1, pic: 3),
          ],
        }),
      );

      final track = (await bilibili().charts('music', limit: 10)).single;

      expect(track.duration, isNull);
      expect(track.partCount, isNull);
      expect(track.playCount, isNull);
      expect(track.coverUrl, isNull);
    });

    test('an entry without a bvid is a ParseFailure', () async {
      respond = (_) => FakeResponse.json(
        ok({
          'list': [
            {'title': 'x'},
          ],
        }),
      );
      await expectLater(
        bilibili().charts('music', limit: 10),
        throwsA(isA<ParseFailure>()),
      );
    });

    test('the weekly chart reads the latest period, whatever order the '
        'periods come in', () async {
      respond = (request) => switch (request.path.split('/').last) {
        'all_period' => FakeResponse.json(
          ok({
            'list': {
              '2026': [
                {'ID': 459, 'priod': 236},
                {'ID': 461, 'priod': 237},
              ],
              '2025': [
                {'ID': 900, 'priod': 180},
              ],
            },
          }),
        ),
        _ => FakeResponse.json(
          ok({
            'list': [
              {
                'music_title': '歌名',
                'creation_bvid': 'BV1xx411c7mD',
                'creation_title': '影片的標題',
                'creation_nickname': 'UP 主',
                'creation_duration': 265,
                'creation_play': 3652505,
                'creation_cover': 'http://i1.hdslb.com/bfs/archive/a.jpg',
              },
            ],
          }),
        ),
      };

      final track = (await bilibili().charts('weekly-hot', limit: 100)).single;

      expect(track.ref.trackId, 'BV1xx411c7mD');
      expect(track.title, '影片的標題');
      expect(track.author, 'UP 主');
      expect(track.duration, const Duration(seconds: 265));
      expect(track.playCount, 3652505);
      expect(track.coverLargeUrl, contains('/bfs/archive/a.jpg@1080w'));
      expect(http.requests.last.uri.queryParameters, {'list_id': '461'});
    });

    test('a weekly chart without any period is a ParseFailure', () async {
      respond = (_) => FakeResponse.json(ok({'list': <String, Object?>{}}));
      await expectLater(
        bilibili().charts('weekly-hot', limit: 100),
        throwsA(isA<ParseFailure>()),
      );
      expect(http.requests, hasLength(1));
    });

    test('risk control (-352) is RateLimited', () async {
      respond = (_) => FakeResponse.json({'code': -352, 'message': '风控校验失败'});
      await expectLater(
        bilibili().charts('music', limit: 10),
        throwsA(isA<RateLimited>()),
      );
    });
  });

  group('resolveStream', () {
    // 2026-01-01 00:00:00 UTC。
    const deadline = 1767225600;
    String cdnUrl(int cid, {String deadlineParam = '$deadline'}) =>
        'https://upos-sz-mirror.bilivideo.com/upgcxcode/$cid-1-30280.m4s'
        '?e=ig8e&deadline=$deadlineParam&gen=playurlv2&upsig=abc123';

    /// 一支三個分 P 的影片：cid 是 101、102、103。
    FakeResponse pages(Uri url) => FakeResponse.json(
      ok([
        {'cid': 101, 'page': 1, 'part': '第一段', 'duration': 60},
        {'cid': 102, 'page': 2, 'part': '第二段', 'duration': 61},
        {'cid': 103, 'page': 3, 'part': '第三段', 'duration': 62},
      ]),
    );

    /// playurl 的 DASH 回應：兩條音訊軌，頻寬高的那條排在後面。
    FakeResponse playurl(Uri url, {String deadlineParam = '$deadline'}) {
      final cid = int.parse(url.queryParameters['cid']!);
      return FakeResponse.json(
        ok({
          'dash': {
            'audio': [
              {
                'id': 30216,
                'baseUrl': cdnUrl(cid + 9000, deadlineParam: deadlineParam),
                'bandwidth': 67000,
                'codecs': 'mp4a.40.2',
              },
              {
                'id': 30280,
                'baseUrl': cdnUrl(cid, deadlineParam: deadlineParam),
                'bandwidth': 132000,
                'codecs': 'mp4a.40.2',
                'SegmentBase': {
                  'Initialization': '0-836',
                  'indexRange': '837-9432',
                },
              },
            ],
          },
        }),
      );
    }

    FakeResponse video(Uri url) => switch (url.path) {
      '/x/player/pagelist' => pages(url),
      '/x/player/playurl' => playurl(url),
      _ => const FakeResponse(404),
    };

    test('resolves the first part to its best DASH audio track', () async {
      respond = video;

      final stream = await bilibili().resolveStream(bv('BV1xx411c7mD'));
      // 媒體請求帶不含結尾斜線的 Referer 與瀏覽器的 User-Agent，不帶憑證：
      // 部分串流網址會拒絕播放器自己的 User-Agent（brief 事實 F4、F22）。
      expect(stream.headers, {
        'Referer': 'https://www.bilibili.com',
        'User-Agent': startsWith('Mozilla/5.0 '),
      });
      expect(
        stream,
        AudioStream(
          url: Uri.parse(cdnUrl(101)),
          headers: stream.headers,
          // 有效期讀自網址的 deadline（brief 事實 F5）。
          expiresAt: DateTime.utc(2026),
          codec: 'mp4a.40.2',
          bitrate: 132000,
          // 音訊軌是單檔 fragmented MP4，playurl 給了 init 與 sidx 的位置
          // （ADR 0040）。
          segmentBase: const SegmentBase(
            initialization: ByteRange(0, 836),
            index: ByteRange(837, 9432),
          ),
          mediaHosts: stream.mediaHosts,
        ),
      );
    });

    for (final (name, audio, expected) in [
      (
        'the snake_case segment_base',
        {
          'segment_base': {
            'initialization': '0-900',
            'index_range': '901-2000',
          },
        },
        const SegmentBase(
          initialization: ByteRange(0, 900),
          index: ByteRange(901, 2000),
        ),
      ),
      ('no segment base', <String, Object?>{}, null),
      (
        'a segment base that is not two ranges',
        {
          'SegmentBase': {'Initialization': '0-836', 'indexRange': 'oops'},
        },
        null,
      ),
    ]) {
      test('reads $name', () async {
        respond = (url) => switch (url.path) {
          '/x/player/pagelist' => pages(url),
          _ => FakeResponse.json(
            ok({
              'dash': {
                'audio': [
                  {'baseUrl': cdnUrl(101), 'bandwidth': 132000, ...audio},
                ],
              },
            }),
          ),
        };

        final stream = await bilibili().resolveStream(bv('BV1xx411c7mD'));
        expect(stream.segmentBase, expected);
      });
    }

    for (final (name, audio, expected) in [
      (
        'backupUrl',
        {
          'backupUrl': [
            'https://b.bilivideo.com/1',
            'https://c.bilivideo.com/1',
          ],
        },
        ['https://b.bilivideo.com/1', 'https://c.bilivideo.com/1'],
      ),
      (
        'the snake_case backup_url',
        {
          'backup_url': ['https://b.bilivideo.com/1'],
        },
        ['https://b.bilivideo.com/1'],
      ),
      ('no backup', <String, Object?>{}, <String>[]),
      (
        'backups that are not URLs, or the main one again',
        {
          'backupUrl': ['', 3, 'b.example/1', cdnUrl(101)],
        },
        <String>[],
      ),
      (
        'a backupUrl that is not a list',
        {'backupUrl': 'https://b.bilivideo.com/1'},
        <String>[],
      ),
    ]) {
      test('reads $name', () async {
        respond = (url) => switch (url.path) {
          '/x/player/pagelist' => pages(url),
          _ => FakeResponse.json(
            ok({
              'dash': {
                'audio': [
                  {'baseUrl': cdnUrl(101), 'bandwidth': 132000, ...audio},
                ],
              },
            }),
          ),
        };
        final stream = await bilibili().resolveStream(bv('BV1xx411c7mD'));
        expect([for (final u in stream.backupUrls) '$u'], expected);
      });
    }

    test('asks pagelist for the cid, then playurl for DASH audio', () async {
      respond = video;
      await bilibili().resolveStream(bv('BV1xx411c7mD'));

      final [pagelist, play] = http.requests;
      expect(pagelist.uri.host, 'api.bilibili.com');
      expect(pagelist.uri.path, '/x/player/pagelist');
      expect(pagelist.uri.queryParameters, {'bvid': 'BV1xx411c7mD'});
      expect(play.uri.path, '/x/player/playurl');
      // fnval=16 是 DASH，音訊是 m4a/AAC（brief 事實 F6）。
      expect(play.uri.queryParameters, {
        'bvid': 'BV1xx411c7mD',
        'cid': '101',
        'fnval': '16',
      });
      for (final request in http.requests) {
        expect(request.headers['User-Agent'], startsWith('Mozilla/5.0'));
        // API 要帶斜線的 Referer 加 Origin（brief 事實 F4）。
        expect(request.headers['Referer'], 'https://www.bilibili.com/');
        expect(request.headers['Origin'], 'https://www.bilibili.com');
        expect(
          request.headers['Cookie'],
          matches(RegExp(r'^buvid3=[0-9A-F-]+infoc;')),
        );
      }
    });

    test('each part of a video resolves to its own stream', () async {
      respond = video;

      final first = await bilibili().resolveStream(bv('BV1xx411c7mD'));
      final second = await bilibili().resolveStream(bv('BV1xx411c7mD?p=2'));
      final third = await bilibili().resolveStream(bv('BV1xx411c7mD?p=3'));

      expect(first.url, Uri.parse(cdnUrl(101)));
      expect(second.url, Uri.parse(cdnUrl(102)));
      expect(third.url, Uri.parse(cdnUrl(103)));
      expect(
        http.requests
            .where((r) => r.uri.path == '/x/player/playurl')
            .map((r) => r.uri.queryParameters['cid']),
        ['101', '102', '103'],
      );
    });

    test('a url without a readable deadline has no expiry', () async {
      // 例如 fixture 裡被遮蔽成 *** 的 deadline。
      respond = (url) => url.path == '/x/player/pagelist'
          ? pages(url)
          : playurl(url, deadlineParam: '***');
      final stream = await bilibili().resolveStream(bv('BV1xx411c7mD'));
      expect(stream.expiresAt, isNull);
      expect(stream.bitrate, 132000);
    });

    group('failures', () {
      Future<void> expectError(String trackId, Matcher matcher) =>
          expectLater(bilibili().resolveStream(bv(trackId)), throwsA(matcher));
      Matcher unavailable(UnavailableReason reason) =>
          isA<Unavailable>().having((e) => e.reason, 'reason', reason);

      test('a part the video does not have is NotFound', () async {
        respond = video;
        await expectError('BV1xx411c7mD?p=4', isA<NotFound>());
      });

      // ?p=1 不收：第一個分 P 的 id 是裸 bvid，一首曲目只有一個 id。
      for (final id in [
        '',
        'av170001',
        'BV1xx411c7mD?p=0',
        'BV1xx411c7mD?p=1',
        'BV1xx411c7mD#2',
      ]) {
        test(
          'a track id that is not a bvid part ("$id") is NotFound',
          () async {
            respond = video;
            await expectError(id, isA<NotFound>());
            expect(http.requests, isEmpty);
          },
        );
      }

      for (final (code, matcher) in [
        (-404, isA<NotFound>()),
        (62002, unavailable(UnavailableReason.copyright)),
        (62012, isA<ParseFailure>()),
        (-10403, unavailable(UnavailableReason.region)),
        (-352, isA<RateLimited>()),
        (-400, isA<ParseFailure>()),
      ]) {
        test('API code $code on pagelist', () async {
          respond = (url) => url.path == '/x/player/pagelist'
              ? FakeResponse.json({'code': code, 'message': 'x'})
              : video(url);
          await expectError('BV1xx411c7mD', matcher);
        });
        test('API code $code on playurl', () async {
          respond = (url) => url.path == '/x/player/playurl'
              ? FakeResponse.json({'code': code, 'message': 'x'})
              : video(url);
          await expectError('BV1xx411c7mD', matcher);
        });
      }

      test('HTTP 412 on playurl is RateLimited', () async {
        respond = (url) => url.path == '/x/player/playurl'
            ? const FakeResponse(412, 'banned')
            : video(url);
        await expectError('BV1xx411c7mD', isA<RateLimited>());
      });

      // 充電專屬的影片（事實 F29）：沒有 DASH，只給一段比全片短的 MP4。
      test('a playurl response with only a preview is trial only', () async {
        respond = (url) => url.path == '/x/player/playurl'
            ? FakeResponse.json(
                ok({
                  'timelength': 280984,
                  'durl': [
                    {'length': 94993, 'url': 'https://example.com/a.mp4'},
                  ],
                }),
              )
            : video(url);
        await expectError(
          'BV1xx411c7mD',
          unavailable(UnavailableReason.trialOnly),
        );
      });

      test('a whole video without DASH audio is a ParseFailure', () async {
        respond = (url) => url.path == '/x/player/playurl'
            ? FakeResponse.json(
                ok({
                  'timelength': 280984,
                  'durl': [
                    {'length': 140000, 'url': 'https://example.com/a.flv'},
                    {'length': 140900, 'url': 'https://example.com/b.flv'},
                  ],
                }),
              )
            : video(url);
        await expectError('BV1xx411c7mD', isA<ParseFailure>());
      });

      test('a playurl response without DASH audio is a ParseFailure', () async {
        respond = (url) => url.path == '/x/player/playurl'
            ? FakeResponse.json(
                ok({
                  'durl': [
                    {'url': 'https://example.com/a.flv'},
                  ],
                }),
              )
            : video(url);
        await expectError('BV1xx411c7mD', isA<ParseFailure>());
      });

      test('a pagelist entry without a cid is a ParseFailure', () async {
        respond = (url) => url.path == '/x/player/pagelist'
            ? FakeResponse.json(
                ok([
                  {'page': 1},
                ]),
              )
            : video(url);
        await expectError('BV1xx411c7mD', isA<ParseFailure>());
      });
    });
  });

  group('media hosts', () {
    final manifest = PluginManifest.parse(
      File('plugins/bilibili/manifest.json').readAsStringSync(),
    );
    final hosts = MediaHosts(manifest.mediaDomains);

    // 每一個的來源在 docs/evidence/077/。
    for (final url in [
      'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/a.m4s',
      'https://upos-bstar1-mirrorakam.akamaized.net/upgcxcode/a.m4s',
      'https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/a.m4s',
      'https://cn-hk-eq-bcache-01.bilivideo.com/upgcxcode/a.m4s',
      'https://upos-sz-302ppio.bilivideo.com/upgcxcode/a.m4s',
      'https://xy1x2x3x4xy.mcdn.bilivideo.cn:8082/v1/resource/a.m4s',
      'https://809a643l.edge.mountaintoys.cn:4483/upgcxcode/a.m4s',
      'https://aecggy4l.nexusedgeio.com:35672/upgcxcode/a.m4s',
    ]) {
      test('${Uri.parse(url).host} is declared', () {
        expect(hosts.allows(Uri.parse(url)), isTrue);
      });
    }

    for (final url in [
      'https://someone-else.akamaized.net/a.m4s',
      'https://other.bilivideo.cn/a.m4s',
      'https://other.mountaintoys.cn/a.m4s',
      'https://192.0.2.1:9810/v1/resource/a.m4s',
      'http://upos-sz-mirrorcos.bilivideo.com/a.m4s',
      'http://127.0.0.1:8080/a.m4s',
    ]) {
      test('$url is not', () {
        expect(hosts.allows(Uri.parse(url)), isFalse);
      });
    }
  });
}
