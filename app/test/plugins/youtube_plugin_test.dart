import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_http.dart';
import '../support/fjs.dart';

/// youtube 插件提交的打包產物在真的引擎裡跑，網路換成手寫的假回應（零聯網），
/// 測送了什麼、挑哪條串流、不能播的原因怎麼分。錄下來的真實回應由
/// `plugin_contract_test.dart` 重播。
void main() {
  late Directory logDir;
  late Log log;
  late PluginHost host;
  late FakeHttp http;
  late FakeResponse Function(Uri url, Map<String, dynamic> body) respond;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_youtube_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    http = FakeHttp(
      (request) => respond(
        request.uri,
        jsonDecode(http.bodies.last) as Map<String, dynamic>,
      ),
    );
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: File('plugins/youtube/manifest.json').readAsStringSync(),
          code: File('plugins/youtube/dist/plugin.js').readAsStringSync(),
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

  Plugin youtube() => host.plugins.single;
  const song = TrackRef(pluginId: 'youtube', trackId: 'song0000001');
  Map<String, dynamic> sent(int index) =>
      jsonDecode(http.bodies[index]) as Map<String, dynamic>;

  Map<String, Object?> runs(String text) => {
    'runs': [
      {'text': text},
    ],
  };

  test('the manifest declares the source mark in the source colour', () {
    final mark = youtube().manifest.mark!;
    expect(mark.short, 'YouTube');
    // 根目錄 DESIGN.md 的音源色。
    expect(mark.color, 0xFFE8372C);
    expect(mark.paths, isNotEmpty);
  });

  group('search', () {
    Map<String, Object?> video(String id, [Map<String, Object?>? more]) => {
      'videoRenderer': {
        'videoId': id,
        'title': {
          'runs': [
            {'text': 'Song '},
            {'text': id},
          ],
        },
        'ownerText': runs('Channel'),
        'lengthText': {'simpleText': '1:02:03'},
        'viewCountText': {'simpleText': '1,851,073,789 views'},
        ...?more,
      },
    };
    List<Object?> sections(List<Object?> items, String? token) => [
      {
        'itemSectionRenderer': {'contents': items},
      },
      if (token != null)
        {
          'continuationItemRenderer': {
            'continuationEndpoint': {
              'continuationCommand': {'token': token},
            },
          },
        },
    ];
    Map<String, Object?> first(List<Object?> items, [String? token]) => {
      'contents': {
        'twoColumnSearchResultsRenderer': {
          'primaryContents': {
            'sectionListRenderer': {'contents': sections(items, token)},
          },
        },
      },
    };
    Map<String, Object?> more(List<Object?> items, [String? token]) => {
      'onResponseReceivedCommands': [
        {
          'appendContinuationItemsAction': {
            'continuationItems': sections(items, token),
          },
        },
      ],
    };

    test('turns videos into tracks and skips everything else', () async {
      respond = (_, _) => FakeResponse.json(
        first([
          {
            'adSlotRenderer': {'videoId': 'advert00001'},
          },
          video('song0000001'),
        ]),
      );
      final results = await youtube().search('a "quoted" 歌');

      expect(results.tracks, const [
        Track(
          ref: song,
          title: 'Song song0000001',
          author: 'Channel',
          duration: Duration(hours: 1, minutes: 2, seconds: 3),
          coverUrl: 'https://i.ytimg.com/vi/song0000001/mqdefault.jpg',
          coverLargeUrl: 'https://i.ytimg.com/vi/song0000001/hq720.jpg',
          playCount: 1851073789,
          url: 'https://www.youtube.com/watch?v=song0000001',
        ),
      ]);
      expect(results.isEnd, isTrue);
      expect(sent(0)['query'], 'a "quoted" 歌');
      expect(sent(0)['params'], 'EgIQAQ==');
    });

    test(
      'a live video has no duration, and its viewers are not plays',
      () async {
        respond = (_, _) => FakeResponse.json(
          first([
            video('live0000001', {
              'lengthText': null,
              'viewCountText': {
                'runs': [
                  {'text': '3,012'},
                  {'text': ' watching'},
                ],
              },
            }),
          ]),
        );
        final track = (await youtube().search('live')).tracks.single;
        expect(track.duration, isNull);
        expect(track.playCount, isNull);
      },
    );

    test(
      'sorting by plays asks for it; sorting by date is not offered',
      () async {
        respond = (_, _) => FakeResponse.json(first([video('song0000001')]));
        expect(youtube().manifest.searchSorts, [
          SearchSort.relevance,
          SearchSort.viewCount,
        ]);
        await youtube().search('q', sort: SearchSort.viewCount);
        expect(sent(0)['params'], 'CAMSAhAB');
      },
    );

    test('the next page uses the token of the page before, once', () async {
      respond = (_, body) => FakeResponse.json(switch (body['continuation']) {
        null => first([video('song0000001')], 'to-2'),
        'to-2' => more([video('song0000002')], 'to-3'),
        _ => more([video('song0000003')]),
      });
      final pages = [
        for (final page in [1, 2, 3]) await youtube().search('q', page: page),
      ];
      expect(
        [for (final p in pages) p.tracks.single.ref.trackId],
        ['song0000001', 'song0000002', 'song0000003'],
      );
      expect([for (final p in pages) p.isEnd], [false, false, true]);
      expect(http.requests, hasLength(3));
      // 重試同一頁用同一個權杖。
      await youtube().search('q', page: 2);
      expect(sent(3)['continuation'], 'to-2');
    });

    test('another query does not use the token of this one', () async {
      respond = (_, body) => FakeResponse.json(
        body['continuation'] == null
            ? first([video('song0000001')], 'after ${body['query']}')
            : more([video('song0000002')]),
      );
      await youtube().search('one');
      await youtube().search('two');
      await youtube().search('one', page: 2);
      expect(sent(2)['continuation'], 'after one');
    });

    test('nothing found is an empty last page', () async {
      respond = (_, _) => FakeResponse.json(
        first([
          {'backgroundPromoRenderer': <String, Object?>{}},
        ]),
      );
      final results = await youtube().search('zzzz');
      expect(results.tracks, isEmpty);
      expect(results.isEnd, isTrue);
    });

    test('a page of another shape is a parse failure', () async {
      respond = (_, _) => FakeResponse.json({'contents': <String, Object?>{}});
      await expectLater(youtube().search('q'), throwsA(isA<ParseFailure>()));
    });

    test('rate limiting is said as such', () async {
      respond = (_, _) => const FakeResponse(429);
      await expectLater(youtube().search('q'), throwsA(isA<RateLimited>()));
    });
  });

  group('resolveStream', () {
    final expire =
        DateTime.now().add(const Duration(hours: 6)).millisecondsSinceEpoch ~/
        1000;
    String mediaUrl(String name, {String? ip = '192.0.2.1', int? expires}) =>
        'https://rr1---sn-example.googlevideo.com/videoplayback'
        '?name=$name&expire=${expires ?? expire}${ip == null ? '' : '&ip=$ip'}';
    Map<String, Object?> aac(
      String url, {
      int bitrate = 130677,
      Map<String, Object?> more = const {},
    }) => {
      'itag': 140,
      'url': url,
      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
      'bitrate': bitrate,
      'initRange': {'start': '0', 'end': '722'},
      'indexRange': {'start': '723', 'end': '1018'},
      ...more,
    };
    FakeResponse playable(List<Object?> formats) => FakeResponse.json({
      'playabilityStatus': {'status': 'OK'},
      'videoDetails': {'isLiveContent': false},
      'streamingData': {'adaptiveFormats': formats},
    });

    test('takes the best plain AAC: no Opus, no compressed loudness, no dub, '
        'nothing without a URL', () async {
      respond = (_, _) => playable([
        aac(mediaUrl('low'), bitrate: 50000),
        aac(mediaUrl('drc'), bitrate: 140000, more: {'isDrc': true}),
        aac(
          mediaUrl('dub'),
          bitrate: 140000,
          more: {
            'audioTrack': {'audioIsDefault': false},
          },
        ),
        {...aac(mediaUrl('none'), bitrate: 140000)}..remove('url'),
        aac(
          mediaUrl('opus'),
          bitrate: 140000,
          more: {'mimeType': 'audio/webm; codecs="opus"'},
        ),
        aac(mediaUrl('best')),
      ]);
      final stream = await youtube().resolveStream(song);

      expect(stream.url.queryParameters['name'], 'best');
      expect(stream.codec, 'mp4a.40.2');
      expect(stream.bitrate, 130677);
      expect(
        stream.expiresAt,
        DateTime.fromMillisecondsSinceEpoch(expire * 1000, isUtc: true),
      );
      expect(
        stream.segmentBase,
        const SegmentBase(
          initialization: ByteRange(0, 722),
          index: ByteRange(723, 1018),
        ),
      );
    });

    test('asks once, as IOS_PRODUCER, without any identity', () async {
      respond = (_, _) => FakeResponse.json({
        'responseContext': {'visitorData': 'SECRET-VISITOR'},
        ...jsonDecode(playable([aac(mediaUrl('a'))]).body) as Map,
      });
      await youtube().resolveStream(song);
      await youtube().resolveStream(song);

      expect(http.requests, hasLength(2));
      for (final (i, request) in http.requests.indexed) {
        expect(request.uri.path, '/youtubei/v1/player');
        expect(request.headers['X-YouTube-Client-Name'], '92');
        expect(
          request.headers.keys.map((k) => k.toLowerCase()),
          isNot(anyOf(contains('cookie'), contains('x-goog-visitor-id'))),
        );
        final client = (sent(i)['context'] as Map)['client'] as Map;
        expect(client['clientName'], 'IOS_PRODUCER');
        expect(http.bodies[i], isNot(contains('SECRET-VISITOR')));
      }
    });

    Matcher unavailable(UnavailableReason reason) =>
        isA<Unavailable>().having((e) => e.reason, 'reason', reason);
    // 真的見過的句子標「實測」（票 079、080）；其他的改了寫法，證明不靠整句。
    for (final (name, status, details, matcher) in [
      (
        'a bot check',
        {
          'status': 'LOGIN_REQUIRED',
          'reason': 'Sign in to confirm you’re not a bot', // 實測
        },
        null,
        isA<SourceBlocked>(),
      ),
      (
        'a captcha',
        {
          'status': 'UNPLAYABLE',
          'reason': 'Video unavailable',
          'errorScreen': {'playerCaptchaViewModel': <String, Object?>{}},
        },
        null,
        isA<SourceBlocked>(),
      ),
      (
        'a session told to come back later',
        {
          'status': 'UNPLAYABLE',
          'reason': 'This content isn’t available, try again later.',
        },
        null,
        isA<SourceBlocked>(),
      ),
      (
        'a private video, though it also asks to sign in',
        {
          'status': 'LOGIN_REQUIRED',
          'reason': 'Private video: sign in if you have access',
        },
        null,
        unavailable(UnavailableReason.private),
      ),
      (
        'an age limit',
        {
          'status': 'LOGIN_REQUIRED',
          'reason': 'Please confirm your age to continue',
        },
        null,
        isA<LoginRequired>(),
      ),
      (
        'a sign-in without a reason, which may be anything',
        {'status': 'LOGIN_REQUIRED', 'reason': 'Please sign in'},
        null,
        unavailable(UnavailableReason.other),
      ),
      (
        'a region limit, said only in the second line',
        {
          'status': 'UNPLAYABLE',
          'reason': 'Video unavailable',
          'errorScreen': {
            'playerErrorMessageRenderer': {
              'subreason': runs('Not available in your country'),
            },
          },
        },
        null,
        unavailable(UnavailableReason.region),
      ),
      (
        'a members-only video',
        {
          'status': 'UNPLAYABLE',
          'reason': 'Join this channel to get access to members-only content',
        },
        null,
        unavailable(UnavailableReason.membershipRequired),
      ),
      (
        'a copyright claim',
        {'status': 'ERROR', 'reason': 'Blocked on copyright grounds'},
        null,
        unavailable(UnavailableReason.copyright),
      ),
      (
        'a live stream',
        {
          'status': 'UNPLAYABLE',
          'reason': 'This live stream recording is not available.', // 實測
        },
        {'isLiveContent': true},
        unavailable(UnavailableReason.live),
      ),
      (
        'a live stream whose sentence changed',
        {'status': 'UNPLAYABLE', 'reason': 'Not here'},
        {'isLiveContent': true},
        unavailable(UnavailableReason.live),
      ),
      (
        'a live stream that says it can play',
        {'status': 'OK'},
        {'isLive': true, 'isLiveContent': true},
        unavailable(UnavailableReason.live),
      ),
      (
        'a stream that has not started',
        {'status': 'LIVE_STREAM_OFFLINE', 'reason': 'Starts in 2 hours'},
        null,
        unavailable(UnavailableReason.live),
      ),
      (
        'a removed video',
        {
          'status': 'ERROR',
          'reason': 'This video has been removed by the uploader',
        },
        null,
        isA<NotFound>(),
      ),
      (
        'no reason worth reading',
        {'status': 'ERROR', 'reason': 'This video is unavailable'}, // 實測
        null,
        unavailable(UnavailableReason.other),
      ),
      ('no status at all', null, null, isA<ParseFailure>()),
    ]) {
      test('$name is told apart', () async {
        respond = (_, _) => FakeResponse.json({
          'playabilityStatus': ?status,
          'videoDetails': ?details,
        });
        await expectLater(youtube().resolveStream(song), throwsA(matcher));
        expect(http.requests, hasLength(1), reason: 'never tries again');
      });
    }

    test(
      'playable without an AAC URL means YouTube blocked this way',
      () async {
        respond = (_, _) => playable([
          {...aac('')}..remove('url'),
        ]);
        await expectLater(
          youtube().resolveStream(song),
          throwsA(isA<SourceBlocked>()),
        );
        expect(http.requests, hasLength(1));
      },
    );

    for (final (status, matcher) in [
      (400, isA<SourceBlocked>()),
      (403, isA<SourceBlocked>()),
      (429, isA<SourceBlocked>()),
      (503, isA<NetworkError>()),
    ]) {
      test('HTTP $status from the player', () async {
        respond = (_, _) => FakeResponse(status);
        await expectLater(youtube().resolveStream(song), throwsA(matcher));
        expect(http.requests, hasLength(1));
      });
    }

    group('a URL the CDN refused', () {
      Future<AudioStream> again(String first, String second) async {
        final urls = [first, second];
        respond = (_, _) => playable([aac(urls.removeAt(0))]);
        await youtube().resolveStream(song);
        try {
          return await youtube().resolveStream(song, refused: true);
        } finally {
          expect(http.requests, hasLength(2), reason: 'asks at most once more');
        }
      }

      test('is a block when nothing changed', () async {
        await expectLater(
          again(mediaUrl('a'), mediaUrl('b')),
          throwsA(isA<SourceBlocked>()),
        );
      });

      test('is replaced when this device moved to another network', () async {
        final stream = await again(
          mediaUrl('a'),
          mediaUrl('b', ip: '2001%3Adb8%3A%3A1'),
        );
        expect(stream.url.queryParameters['name'], 'b');
      });

      test('is replaced when it had expired', () async {
        final stream = await again(mediaUrl('a', expires: 1), mediaUrl('b'));
        expect(stream.url.queryParameters['name'], 'b');
      });

      test('is a block when the URL names no address', () async {
        await expectLater(
          again(mediaUrl('a', ip: null), mediaUrl('b', ip: null)),
          throwsA(isA<SourceBlocked>()),
        );
      });

      test('never puts an address in the log', () async {
        await expectLater(
          again(mediaUrl('a'), mediaUrl('b')),
          throwsA(isA<SourceBlocked>()),
        );
        await log.close(); // 寫完再讀。
        final text = File('${logDir.path}/${Log.fileName}').readAsStringSync();
        expect(text, contains('source_blocked'));
        expect(text, isNot(contains('192.0.2.1')));
      });
    });

    test('an id that is not a video id is not sent', () async {
      respond = (_, _) => fail('sent');
      await expectLater(
        youtube().resolveStream(
          const TrackRef(pluginId: 'youtube', trackId: 'short'),
        ),
        throwsA(isA<NotFound>()),
      );
    });
  });

  group('trackInfo', () {
    FakeResponse watch(Map<String, Object?> primary) => FakeResponse.json({
      'contents': {
        'twoColumnWatchNextResults': {
          'results': {
            'results': {
              'contents': [
                {'videoPrimaryInfoRenderer': primary},
              ],
            },
          },
        },
      },
    });

    for (final (text, day) in [
      ('Oct 24, 2009', DateTime.utc(2009, 10, 24, 12)),
      ('Streamed live on Feb 3, 2025', DateTime.utc(2025, 2, 3, 12)),
      ('Premiered 5 hours ago', null),
    ]) {
      test('the date "$text"', () async {
        respond = (_, _) => watch({
          'dateText': {'simpleText': text},
        });
        expect((await youtube().trackInfo(song)).publishedAt, day);
      });
    }

    test('people watching a live stream are not plays', () async {
      respond = (_, _) => watch({
        'viewCount': {
          'videoViewCountRenderer': {
            'originalViewCount': '3012',
            'isLive': true,
          },
        },
      });
      expect((await youtube().trackInfo(song)).playCount, isNull);
    });

    test('a page without the video is unavailable', () async {
      respond = (_, _) => FakeResponse.json({'contents': <String, Object?>{}});
      await expectLater(youtube().trackInfo(song), throwsA(isA<Unavailable>()));
    });
  });

  test('a charts page without a playlist is a parse failure', () async {
    respond = (_, _) => FakeResponse.json({'contents': <String, Object?>{}});
    await expectLater(youtube().charts(), throwsA(isA<ParseFailure>()));
    expect(http.requests.single.uri.host, 'music.youtube.com');
  });
}
