import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/remote_playlist.dart';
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

    test('a broken row is left out, the others stay', () async {
      respond = (_, _) => FakeResponse.json(
        first([
          video('song0000001'),
          null,
          video('song0000002', {'title': null}),
          video('short'),
          {
            'videoRenderer': {'title': runs('no id')},
          },
          {'videoRenderer': null},
          {'videoRenderer': 'text'},
          video('song0000003'),
        ]),
      );
      expect(
        [for (final t in (await youtube().search('q')).tracks) t.ref.trackId],
        ['song0000001', 'song0000003'],
      );
    });

    test('rows of which none can be read are a parse failure', () async {
      respond = (_, _) => FakeResponse.json(
        first([
          video('song0000001', {'title': null}),
          video('song0000002', {'title': null}),
        ]),
      );
      await expectLater(youtube().search('q'), throwsA(isA<ParseFailure>()));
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
        'unusual traffic',
        {
          'status': 'UNPLAYABLE',
          'reason':
              'We have seen unusual traffic from your network. '
              'Try again later.',
        },
        null,
        isA<SourceBlocked>(),
      ),
      // yt-dlp `_video.py` 記的句子：整個 session 被限流，最多一小時。
      (
        'a rate-limited session',
        {
          'status': 'UNPLAYABLE',
          'reason': 'This content isn’t available, try again later.',
        },
        null,
        isA<SourceBlocked>(),
      ),
      (
        'a rate-limited session, said in two parts',
        {
          'status': 'ERROR',
          'reason': 'Video unavailable',
          'errorScreen': {
            'playerErrorMessageRenderer': {
              'subreason': runs(
                "This content isn't available right now. Try again later",
              ),
            },
          },
        },
        null,
        isA<SourceBlocked>(),
      ),
      (
        'content that is not available, without trying again',
        {'status': 'ERROR', 'reason': 'This content isn’t available'},
        null,
        unavailable(UnavailableReason.other),
      ),
      (
        'an error that only says to try again later',
        {
          'status': 'ERROR',
          'reason': 'An error occurred. Please try again later.',
        },
        null,
        unavailable(UnavailableReason.other),
      ),
      (
        'a stream that just ended and has no audio yet',
        {'status': 'OK'},
        {'isLiveContent': true},
        unavailable(UnavailableReason.live),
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
      /// 先給一條，之後每一條都是上一條被拒絕才要的。
      Future<AudioStream> refusedEach(List<String> urls) async {
        final left = [...urls];
        respond = (_, _) => playable([aac(left.removeAt(0))]);
        var stream = await youtube().resolveStream(song);
        expect(stream.blockedIfRefused, isFalse);
        while (left.isNotEmpty) {
          stream = await youtube().resolveStream(song, refused: true);
        }
        return stream;
      }

      const moved = '2001%3Adb8%3A%3A1';

      test('is replaced once, and the new one is the last chance', () async {
        final stream = await refusedEach([mediaUrl('a'), mediaUrl('b')]);
        expect(stream.url.queryParameters['name'], 'b');
        expect(stream.blockedIfRefused, isTrue);
        expect(http.requests, hasLength(2));
      });

      test('twice from the same address is a block', () async {
        await expectLater(
          refusedEach([mediaUrl('a'), mediaUrl('b'), mediaUrl('c')]),
          throwsA(isA<SourceBlocked>()),
        );
        expect(http.requests, hasLength(3));
      });

      test('twice without an address to compare is a block', () async {
        await expectLater(
          refusedEach([
            for (final name in ['a', 'b', 'c']) mediaUrl(name, ip: null),
          ]),
          throwsA(isA<SourceBlocked>()),
        );
      });

      test(
        'is replaced whenever this device moved to another network',
        () async {
          final stream = await refusedEach([
            mediaUrl('a'),
            mediaUrl('b'),
            mediaUrl('c', ip: moved),
          ]);
          expect(stream.url.queryParameters['name'], 'c');
          expect(stream.blockedIfRefused, isFalse);
        },
      );

      test('is replaced when it had expired', () async {
        final stream = await refusedEach([
          mediaUrl('a', expires: 1),
          mediaUrl('b'),
        ]);
        expect(stream.url.queryParameters['name'], 'b');
        expect(stream.blockedIfRefused, isFalse);
      });

      test('after a block, playing it again starts over', () async {
        final names = ['a', 'b', 'c', 'd', 'e'];
        respond = (_, _) => playable([aac(mediaUrl(names.removeAt(0)))]);
        await youtube().resolveStream(song);
        await youtube().resolveStream(song, refused: true);
        await expectLater(
          youtube().resolveStream(song, refused: true),
          throwsA(isA<SourceBlocked>()),
        );
        expect((await youtube().resolveStream(song)).blockedIfRefused, isFalse);
        final again = await youtube().resolveStream(song, refused: true);
        expect(again.url.queryParameters['name'], 'e');
      });

      test('never puts an address in the log', () async {
        await expectLater(
          refusedEach([mediaUrl('a'), mediaUrl('b'), mediaUrl('c')]),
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

  group('charts', () {
    Map<String, Object?> row(String id, {String? title = 'Song'}) => {
      'lockupViewModel': {
        'contentId': id,
        'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
        'metadata': {
          'lockupMetadataViewModel': {
            'title': {'content': title},
          },
        },
      },
    };
    void chart(List<Object?> rows) {
      Map<String, Object?> page(String kind, List<Object?> sections) => {
        'contents': {
          kind: {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {'contents': sections},
                  },
                },
              },
            ],
          },
        },
      };
      respond = (_, body) => FakeResponse.json(
        body['browseId'] == 'FEmusic_charts'
            ? page('singleColumnBrowseResultsRenderer', [
                {
                  'musicCarouselShelfRenderer': {
                    'contents': [
                      null,
                      {
                        'musicTwoRowItemRenderer': {
                          'navigationEndpoint': {
                            'browseEndpoint': {'browseId': 'VLPLfake'},
                          },
                        },
                      },
                    ],
                  },
                },
              ])
            : page('twoColumnBrowseResultsRenderer', [
                {
                  'itemSectionRenderer': {'contents': rows},
                },
              ]),
      );
    }

    test('a broken row is left out and the next one moves up', () async {
      chart([
        row('song0000001'),
        null,
        row('song0000002', title: null),
        row('short'),
        {'lockupViewModel': null},
        row('song0000003'),
        row('song0000004'),
      ]);
      expect(
        [
          for (final t in await youtube().charts('videos', limit: 2))
            t.ref.trackId,
        ],
        ['song0000001', 'song0000003'],
      );
    });

    test('rows of which none can be read are a parse failure', () async {
      chart([row('song0000001', title: null)]);
      await expectLater(
        youtube().charts('videos', limit: 10),
        throwsA(isA<ParseFailure>()),
      );
    });
  });

  test('new this week is one public playlist of the ordinary YouTube, without '
      'asking YouTube Music', () async {
    respond = (_, _) => FakeResponse.json({'contents': <String, Object?>{}});
    await expectLater(
      youtube().charts('new-this-week', limit: 10),
      throwsA(isA<ParseFailure>()),
    );
    expect(http.requests.single.uri.host, 'www.youtube.com');
    expect(sent(0)['browseId'], 'VLOLPPnm121Qlcoo7kKykmswKG0IepmDUVpag');
  });

  // 不提供 YouTube Music 的地方，每一頁都只有這個。
  Map<String, Object?> notOffered({String? icon, String text = 'Sorry'}) => {
    'contents': {
      'singleColumnBrowseResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'itemSectionRenderer': {
                        'contents': [
                          {
                            'messageRenderer': {
                              'text': runs(text),
                              'icon': {'iconType': ?icon},
                            },
                          },
                        ],
                      },
                    },
                  ],
                },
              },
            },
          },
        ],
      },
    },
  };

  for (final (name, page) in [
    ('the icon', notOffered(icon: 'MUSIC_UNAVAILABLE')),
    (
      'the sentence',
      notOffered(text: "YouTube Music isn't available in your country, but"),
    ),
  ]) {
    test('a place without YouTube Music is known by $name, and nothing more '
        'is asked', () async {
      respond = (_, _) => FakeResponse.json(page);
      await expectLater(
        youtube().charts('videos', limit: 10),
        throwsA(
          isA<Unavailable>().having(
            (e) => e.reason,
            'reason',
            UnavailableReason.region,
          ),
        ),
      );
      expect(http.requests, hasLength(1));
    });
  }

  test('an empty item on the charts page is a parse failure, not a crash of '
      'the plugin', () async {
    respond = (_, _) => FakeResponse.json({
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'itemSectionRenderer': {
                          'contents': [null],
                        },
                      },
                    ],
                  },
                },
              },
            },
          ],
        },
      },
    });
    await expectLater(
      youtube().charts('videos', limit: 10),
      throwsA(isA<ParseFailure>()),
    );
    await log.close(); // 寫完再讀。
    expect(
      File('${logDir.path}/${Log.fileName}').readAsStringSync(),
      contains('the charts page links to no playlist'),
    );
  });

  test('another message on the charts page is still a parse failure', () async {
    respond = (_, _) =>
        FakeResponse.json(notOffered(text: 'Something went wrong'));
    await expectLater(
      youtube().charts('videos', limit: 10),
      throwsA(isA<ParseFailure>()),
    );
  });

  test('a charts page without a playlist is a parse failure', () async {
    respond = (_, _) => FakeResponse.json({'contents': <String, Object?>{}});
    await expectLater(
      youtube().charts('videos', limit: 10),
      throwsA(isA<ParseFailure>()),
    );
    expect(http.requests.single.uri.host, 'music.youtube.com');
  });

  group('readPlaylist', () {
    const playlist = RemotePlaylistRef(
      pluginId: 'youtube',
      playlistId: 'PLmadeup',
    );

    List<Object> videos(int from, int count) => [
      for (var i = from; i < from + count; i++)
        {
          'lockupViewModel': {
            'contentId': 'v${'$i'.padLeft(10, '0')}',
            'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
            'metadata': {
              'lockupMetadataViewModel': {
                'title': {'content': 'Video $i'},
              },
            },
          },
        },
    ];
    Object next(String token) => {
      'continuationItemViewModel': {
        'continuationCommand': {
          'innertubeCommand': {
            'continuationCommand': {'token': token},
          },
        },
      },
    };
    FakeResponse firstPage(
      String count,
      List<Object> items, {
      List<Object> outside = const [],
      String? hidden,
    }) => FakeResponse.json({
      'header': {
        'pageHeaderRenderer': {
          'content': {
            'pageHeaderViewModel': {
              'title': {
                'dynamicTextViewModel': {
                  'text': {'content': 'Mix'},
                },
              },
              'metadata': {
                'contentMetadataViewModel': {
                  'metadataRows': [
                    {
                      'metadataParts': [
                        {
                          'avatarStack': {
                            'avatarStackViewModel': {
                              'text': {'content': 'by Someone'},
                            },
                          },
                        },
                      ],
                    },
                    {
                      'metadataParts': [
                        {
                          'text': {'content': count},
                        },
                        {
                          'text': {'content': '1,234 views'},
                        },
                      ],
                    },
                  ],
                },
              },
            },
          },
        },
      },
      if (hidden != null)
        'alerts': [
          {
            'alertWithButtonRenderer': {
              'text': {'simpleText': hidden},
            },
          },
        ],
      'contents': {
        'twoColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'itemSectionRenderer': {'contents': items},
                      },
                      ...outside,
                    ],
                  },
                },
              },
            },
          ],
        },
      },
    });

    test('reads the next page with the token of this one', () async {
      respond = (_, body) => body.containsKey('continuation')
          ? FakeResponse.json({
              'onResponseReceivedActions': [
                {
                  'appendContinuationItemsAction': {
                    'continuationItems': videos(100, 50),
                  },
                },
              ],
            })
          : firstPage('150 videos', [...videos(0, 100), next('T/1')]);
      final first = await youtube().readPlaylist(playlist);
      expect(sent(0)['browseId'], 'VLPLmadeup');
      expect(first.playlist!.author, 'Someone');
      expect(first.playlist!.trackCount, 150);
      expect(first.playlist!.playCount, 1234);
      final second = await youtube().readPlaylist(
        playlist,
        pageToken: first.nextPageToken,
      );
      expect(sent(1)['continuation'], 'T/1');
      expect(second.tracks, hasLength(50));
      expect(second.nextPageToken, isNull);
    });

    test('counts hidden and unreadable videos, and does not follow the '
        'token to the recommendations', () async {
      respond = (_, _) => firstPage(
        '10 videos',
        [
          ...videos(0, 2),
          {
            'lockupViewModel': {'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO'},
          },
        ],
        outside: [next('T')],
        hidden: '7 unavailable videos are hidden',
      );
      final page = await youtube().readPlaylist(playlist);
      expect(page.tracks, hasLength(2));
      expect(page.unavailableCount, 8);
      expect(page.nextPageToken, isNull);
    });

    test('reads the header of an official playlist', () async {
      respond = (_, _) => FakeResponse.json({
        'header': {
          'playlistHeaderRenderer': {
            'title': {'simpleText': 'Official Mix'},
            'numVideosText': {
              'runs': [
                {'text': '2'},
                {'text': ' videos'},
              ],
            },
            'ownerText': runs('YouTube Music'),
            'descriptionText': {'simpleText': 'About it'},
            'viewCountText': {'simpleText': 'No views'},
          },
        },
        'onResponseReceivedActions': [
          {
            'appendContinuationItemsAction': {
              'continuationItems': videos(0, 2),
            },
          },
        ],
      });
      final page = await youtube().readPlaylist(playlist);
      expect(page.playlist!.title, 'Official Mix');
      expect(page.playlist!.author, 'YouTube Music');
      expect(page.playlist!.description, 'About it');
      expect(page.playlist!.trackCount, 2);
      // 官方歌單一律寫 No views，不是真的沒人聽。
      expect(page.playlist!.playCount, isNull);
    });

    test('the next page of an official playlist repeats this one: only the '
        'new videos count, also after the engine restarted', () async {
      const official = RemotePlaylistRef(
        pluginId: 'youtube',
        playlistId: 'RDCLAKmadeup',
      );
      // 第 5 支沒有標題：兩頁都有它，只算一次。
      List<Object> withBroken(int from) => [
        for (final (i, video) in videos(from, 100).indexed)
          from + i == 5
              ? {
                  'lockupViewModel': {
                    'contentId': 'v0000000005',
                    'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
                  },
                }
              : video,
      ];
      respond = (_, body) => body.containsKey('continuation')
          ? FakeResponse.json({
              'onResponseReceivedActions': [
                {
                  'appendContinuationItemsAction': {
                    'continuationItems': withBroken(1),
                  },
                },
              ],
            })
          : firstPage('101 videos', [...withBroken(0), next('T')]);
      final first = await youtube().readPlaylist(official);
      expect(first.unavailableCount, 1);
      final restarted = PluginHost(
        bundles: [
          PluginBundle(
            manifest: File('plugins/youtube/manifest.json').readAsStringSync(),
            code: File('plugins/youtube/dist/plugin.js').readAsStringSync(),
          ),
        ],
        log: log,
        httpAdapter: http,
      );
      addTearDown(restarted.close);
      final second = await restarted.plugins.single.readPlaylist(
        official,
        pageToken: first.nextPageToken,
      );
      expect(second.tracks.map((t) => t.title), ['Video 100']);
      expect(second.unavailableCount, 0);
      expect(second.nextPageToken, isNull);
    });

    test('the same token again is a failure, not another page', () async {
      respond = (_, body) => body.containsKey('continuation')
          ? FakeResponse.json({
              'onResponseReceivedActions': [
                {
                  'appendContinuationItemsAction': {
                    'continuationItems': [...videos(100, 100), next('T')],
                  },
                },
              ],
            })
          : firstPage('', [...videos(0, 100), next('T')]);
      final first = await youtube().readPlaylist(playlist);
      expect(first.playlist!.trackCount, isNull);
      await expectLater(
        youtube().readPlaylist(playlist, pageToken: first.nextPageToken),
        throwsA(isA<ParseFailure>()),
      );
    });

    test('a playlist that does not exist is not found', () async {
      respond = (_, _) => FakeResponse.json({
        'alerts': [
          {
            'alertRenderer': {
              'type': 'ERROR',
              'text': runs('The playlist does not exist.'),
            },
          },
        ],
      });
      await expectLater(
        youtube().readPlaylist(playlist),
        throwsA(isA<NotFound>()),
      );
    });

    test('a page of another shape is a parse failure', () async {
      respond = (_, _) => FakeResponse.json({'contents': <String, Object>{}});
      await expectLater(
        youtube().readPlaylist(playlist),
        throwsA(isA<ParseFailure>()),
      );
      await expectLater(
        youtube().recommendedPlaylists(),
        throwsA(isA<ParseFailure>()),
      );
    });
  });

  group('recommendedPlaylists', () {
    Object card(
      String id,
      String title, {
      String subtitle = 'Someone • 1K views',
      String cover = 'https://yt3.ggpht.com/c',
    }) => {
      'musicTwoRowItemRenderer': {
        'title': runs(title),
        'subtitle': runs(subtitle),
        'navigationEndpoint': {
          'browseEndpoint': {'browseId': id},
        },
        'thumbnailRenderer': {
          'musicThumbnailRenderer': {
            'thumbnail': {
              'thumbnails': [
                {'url': '$cover=s192'},
                {'url': '$cover=s576'},
              ],
            },
          },
        },
      },
    };
    void home(List<Object> cards) => respond = (_, _) => FakeResponse.json({
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'musicCarouselShelfRenderer': {'contents': cards},
                      },
                    ],
                  },
                },
              },
            },
          ],
        },
      },
    });

    test(
      'takes user playlists and official ones, not radios or albums',
      () async {
        home([
          card('VLPLuser', 'By a user'),
          card('VLRDCLAKofficial', 'Official', subtitle: 'Artist A, Artist B'),
          card('VLRDAMPLradio', 'Radio'),
          card('MPREalbum', 'Album'),
        ]);
        final [user, official] = await youtube().recommendedPlaylists();
        expect(user.ref.playlistId, 'PLuser');
        expect(user.author, 'Someone');
        expect(user.playCount, 1000);
        expect(official.ref.playlistId, 'RDCLAKofficial');
        // 官方歌單的副標是裡面有誰的歌，不是建立者。
        expect(official.author, 'YouTube Music');
        expect(official.description, 'Artist A, Artist B');
      },
    );

    test('a broken one is left out, the others stay', () async {
      home([
        card('VLPLblank', '  '),
        card('VLPLcover', 'Bad cover', cover: '//a/b'),
        card('VLPLlong${'g' * 300}', 'Bad id'),
        card('VLPLgood', 'Good'),
      ]);
      final playlists = await youtube().recommendedPlaylists();
      expect(playlists.map((p) => p.title), ['Bad cover', 'Good']);
      expect(playlists.first.coverUrl, isNull);
    });

    group('in a place without YouTube Music', () {
      Object lockup(Object? id, Object? title, {Object? sources}) => {
        'richItemRenderer': {
          'content': {
            'lockupViewModel': {
              'contentId': id,
              'metadata': {
                'lockupMetadataViewModel': {
                  'title': {'content': title},
                },
              },
              'contentImage': {
                'collectionThumbnailViewModel': {
                  'primaryThumbnail': {
                    'thumbnailViewModel': {
                      'image': {
                        'sources':
                            sources ??
                            [
                              for (final size in [180, 640, 1200])
                                {'url': 'https://i9.ytimg.com/$size?rs=x'},
                            ],
                      },
                    },
                  },
                },
              },
            },
          },
        },
      };
      void channel(List<List<Object?>> rows) => respond = (_, body) =>
          FakeResponse.json(
            body['browseId'] == 'FEmusic_home'
                ? notOffered(icon: 'MUSIC_UNAVAILABLE')
                : {
                    'contents': {
                      'twoColumnBrowseResultsRenderer': {
                        'tabs': [
                          {
                            'tabRenderer': {
                              'content': {
                                'richGridRenderer': {
                                  'contents': [
                                    null,
                                    for (final row in rows)
                                      {
                                        'richSectionRenderer': {
                                          'content': {
                                            'richShelfRenderer': {
                                              'contents': row,
                                            },
                                          },
                                        },
                                      },
                                  ],
                                },
                              },
                            },
                          },
                        ],
                      },
                    },
                  },
          );

      test('it takes the official playlists of the music channel, each once, '
          'up to the limit', () async {
        channel([
          [
            lockup('RDCLAKone', 'One'),
            null,
            lockup('song0000001', 'A video'),
            lockup('PLother', 'Not official'),
            lockup('RDCLAKblank', ' '),
          ],
          [lockup('RDCLAKone', 'One'), lockup('RDCLAKtwo', 'Two')],
          [lockup('RDCLAKthree', 'Three')],
        ]);
        final playlists = await youtube().recommendedPlaylists(limit: 2);
        expect(playlists.map((p) => p.ref.playlistId), [
          'RDCLAKone',
          'RDCLAKtwo',
        ]);
        expect(playlists.first.author, 'YouTube Music');
        expect(playlists.first.coverUrl, 'https://i9.ytimg.com/180?rs=x');
        expect(playlists.first.coverLargeUrl, 'https://i9.ytimg.com/640?rs=x');
        expect(sent(1)['browseId'], 'UC-9-kyTW8ZkZNDHQJ6FgpwQ');
        expect(http.requests, hasLength(2));
        expect(http.requests.last.uri.host, 'www.youtube.com');
      });

      test('one with broken covers is left out, the others stay', () async {
        channel([
          [
            lockup('RDCLAKone', 'One'),
            lockup('RDCLAKbroken', 'Broken', sources: 'x'),
            lockup('RDCLAKtwo', 'Two'),
          ],
        ]);
        final playlists = await youtube().recommendedPlaylists();
        expect(playlists.map((p) => p.title), ['One', 'Two']);
      });

      test('a channel without them is a parse failure', () async {
        channel([
          [lockup('song0000001', 'A video')],
        ]);
        await expectLater(
          youtube().recommendedPlaylists(),
          throwsA(isA<ParseFailure>()),
        );
      });
    });

    test('no playlists at all is a parse failure', () async {
      home([card('MPREalbum', 'Album')]);
      await expectLater(
        youtube().recommendedPlaylists(),
        throwsA(isA<ParseFailure>()),
      );
    });
  });
}
