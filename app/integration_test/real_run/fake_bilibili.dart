import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../test/support/fragmented_mp4.dart';
import 'fake_netease.dart';

/// 實跑用的假 B 站：`tool/real_run.dart --fake` 時 App 的所有連線都到這裡，
/// 不碰真的 B 站與擁有者的帳號、不受風控影響，情境可以跑很多次。開的仍是真的
/// App、真的插件與播放器。網易雲的連線交給 [FakeNetease]。
///
/// 只聽 127.0.0.1。排行榜、搜尋（每次 20 首）、分 P、影片資訊、playurl、封面都
/// 有；音訊是無聲的 fragmented MP4，網址照 CDN 的規矩：沒帶 Referer 與瀏覽器的
/// User-Agent，或 `Range` 沒寫結尾，就回 403。
///
/// 也扮 YouTube（InnerTube 的搜尋兩頁、排行榜、曲目資訊、解析）：App 打包的插件
/// 都會連，沒有它首頁與搜尋就多一塊錯誤。
class FakeBilibili extends HttpOverrides {
  FakeBilibili._(this._server) {
    _server.listen((r) => unawaited(_handle(r).catchError((Object _) {})));
  }

  static Future<FakeBilibili> start() async =>
      FakeBilibili._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  /// 每首的長度。
  static const length = Duration(seconds: 180);

  /// 這幾首（從 0 數）的播放網址有問題（插件的媒體網域，決定 0038）：主機沒宣告、
  /// 只有備用網址宣告過、宣告過的主機把它轉去沒宣告的。
  static const undeclared = 3;
  static const undeclaredMain = 4;
  static const redirectedAway = 5;

  /// 沒宣告的媒體主機；[hosts] 裡有它就是連過去了。
  static const undeclaredHost = 'media.undeclared.example';
  static const _mediaHost = 'upos-sz-mirror.bilivideo.com';

  /// App 連過的主機。
  final hosts = <String>{};

  /// 這幾首（從 0 數）是多 P。
  static const _parts = {2: 4, 7: 12};

  final HttpServer _server;
  final _netease = FakeNetease(cover: _cover);
  final _file = FragmentedMp4(fragments: length.inSeconds ~/ 5);

  /// YouTube 的這幾首（從 0 數）播不了：直播中、私人、要求驗證。
  static const youtubeLive = 3;
  static const youtubePrivate = 4;
  static const youtubeBlocked = 5;

  /// 連到別的主機的都改連這裡；本機的（本機轉送、假 CDN）照舊。
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        // 環境變數設了代理時也直連。
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (url, proxyHost, proxyPort) {
          hosts.add(url.host);
          tries.add(url.host);
          if (down.any(url.host.contains)) {
            // 沒有人聽的埠：連線被拒。
            return Socket.startConnect(InternetAddress.loopbackIPv4, 1);
          }
          return url.host == InternetAddress.loopbackIPv4.address
              ? Socket.startConnect(url.host, url.port)
              : Socket.startConnect(InternetAddress.loopbackIPv4, _server.port);
        };

  static String _bvid(int i) => 'BV1fake${'$i'.padLeft(5, '0')}';

  static int _index(Uri url) =>
      int.parse(url.queryParameters['bvid']!.substring(7));

  static Map<String, Object?> _video(int i) => {
    'aid': 1000 + i,
    'bvid': _bvid(i),
    'title': '假的歌 $i 一首標題有點長、用來看排版會不會截斷的歌',
    'pic': '//i0.hdslb.com/bfs/archive/$i.jpg',
  };

  /// 主機名稱裡有這些字的連不上，例如 `youtube`；連線就失敗，看網路的也看得出來。
  static Set<String> down = {};

  /// 每一次連線的主機，依時間。
  static final tries = <String>[];

  /// 所有音源的 API 都連不上；已經載過的封面不受影響。
  static bool offline = false;

  /// false 是 YouTube Music 不提供服務的地方；一般的 YouTube 照常。
  static bool youtubeMusic = true;

  Future<void> _handle(HttpRequest request) async {
    final url = request.uri;
    final response = request.response;
    // 還開著的舊連線也要斷。
    if (offline || down.any((request.headers.host ?? '').contains)) {
      return (await response.detachSocket(writeHeaders: false)).destroy();
    }
    if (FakeNetease.handles(request.headers.host ?? '')) {
      return _netease.handle(request);
    }
    if (url.path == '/audio.m4s') return _audio(request);
    if (url.path == '/away.m4s') {
      return response.redirect(Uri.https(undeclaredHost, '/audio.m4s'));
    }
    if (url.path == '/videoplayback') return _audio(request, anyone: true);
    if (url.path.startsWith('/youtubei/v1/')) return _youtube(request);
    if (url.path.startsWith('/bfs/') || url.path.startsWith('/vi/')) {
      response.headers.contentType = ContentType('image', 'png');
      // YouTube 的縮圖是 16:9。
      final youtube = url.path.startsWith('/vi/');
      response.add(_cover(url.path.hashCode, width: youtube ? 284 : 160));
      return response.close();
    }
    final minute = '${length.inMinutes}:00';
    final data = switch (url.path) {
      '/x/web-interface/search/type' => {
        'numPages': 1,
        'result': [
          for (var i = 0; i < 20; i++)
            {
              ..._video(i),
              'author': '作者 $i',
              'duration': minute,
              'play': 12345 * (i + 1),
            },
        ],
      },
      '/x/v3/fav/resource/infos' => [
        for (var i = 0; i < 20; i++) {'bvid': _bvid(i), 'page': _parts[i] ?? 1},
      ],
      '/x/copyright-music-publicity/toplist/all_period' => {
        'list': {
          '2026': [
            {'ID': 1, 'priod': 1},
          ],
        },
      },
      '/x/copyright-music-publicity/toplist/music_list' => {
        'list': [
          for (var i = 120; i < 140; i++)
            {
              'creation_bvid': _bvid(i),
              'creation_title': '每週熱榜的假歌 $i',
              'creation_nickname': '作者 $i',
              'creation_duration': length.inSeconds,
              'creation_cover': 'https://i0.hdslb.com/bfs/archive/$i.jpg',
              'creation_play': 4321 * i,
            },
        ],
      },
      '/x/web-interface/ranking/v2' => {
        'list': [
          for (var i = 20; i < 120; i++)
            {
              ..._video(i),
              'owner': {'name': '作者 $i'},
              'duration': length.inSeconds,
              'videos': 1,
              'stat': {'view': 54321 * (i + 1)},
            },
        ],
      },
      '/x/player/pagelist' => [
        for (var p = 1; p <= (_parts[_index(url)] ?? 1); p++)
          {
            'cid': _index(url) * 100 + p,
            'page': p,
            'part': '第 $p 段',
            'duration': length.inSeconds,
          },
      ],
      '/x/player/playurl' => {
        'dash': {
          'audio': [
            {
              ..._urls(url.queryParameters['cid']!),
              'bandwidth': 134695,
              'codecs': 'mp4a.40.2',
              'SegmentBase': {
                'Initialization': '${_file.segmentBase.initialization}',
                'indexRange': '${_file.segmentBase.index}',
              },
            },
          ],
        },
      },
      '/x/web-interface/wbi/view' => {
        'pubdate': 1767225600,
        'desc': '假的簡介。',
        'stat': {'view': 1, 'like': 2, 'reply': 3},
      },
      _ => null,
    };
    if (data == null) response.statusCode = HttpStatus.notFound;
    response.headers.contentType = ContentType.json;
    response.add(utf8.encode(jsonEncode({'code': 0, 'data': data})));
    await response.close();
  }

  static String _videoId(int i) => 'fake${'$i'.padLeft(7, '0')}';

  static Future<void> _reply(HttpRequest request, Object json) {
    request.response
      ..headers.contentType = ContentType.json
      ..add(utf8.encode(jsonEncode(json)));
    return request.response.close();
  }

  Future<void> _youtube(HttpRequest request) async {
    final body =
        jsonDecode(await utf8.decodeStream(request)) as Map<String, dynamic>;
    final minute = '${length.inMinutes}:00';
    String title(int i) => 'YouTube 假的歌 $i 一首標題有點長、用來看排版的歌';
    Map<String, Object?> text(String text) => {
      'runs': [
        {'text': text},
      ],
    };
    List<Object?> results(int from, String? token) => [
      {
        'itemSectionRenderer': {
          'contents': [
            for (var i = from; i < from + 20; i++)
              {
                'videoRenderer': {
                  'videoId': _videoId(i),
                  'title': text(title(i)),
                  'ownerText': text('頻道 $i'),
                  if (i != youtubeLive) ...{
                    'lengthText': {'simpleText': minute},
                    'viewCountText': {'simpleText': '${i + 1},234,567 views'},
                  },
                },
              },
          ],
        },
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
    Map<String, Object?> tab(String page, List<Object?> sections) => {
      'contents': {
        page: {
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
    await _reply(request, switch (request.uri.pathSegments.last) {
      'search' when body['continuation'] != null => {
        'onResponseReceivedCommands': [
          {
            'appendContinuationItemsAction': {
              'continuationItems': results(20, null),
            },
          },
        ],
      },
      'search' => {
        'contents': {
          'twoColumnSearchResultsRenderer': {
            'primaryContents': {
              'sectionListRenderer': {'contents': results(0, 'page 2')},
            },
          },
        },
      },
      'browse'
          when !youtubeMusic && '${body['browseId']}'.startsWith('FEmusic') =>
        tab('singleColumnBrowseResultsRenderer', [
          {
            'itemSectionRenderer': {
              'contents': [
                {
                  'messageRenderer': {
                    'text': text(
                      "YouTube Music isn't available in your country, but you "
                      'can try the YouTube app instead',
                    ),
                    'icon': {'iconType': 'MUSIC_UNAVAILABLE'},
                  },
                },
              ],
            },
          },
        ]),
      // 官方 Music 頻道：列官方歌單。
      'browse' when '${body['browseId']}'.startsWith('UC') => {
        'contents': {
          'twoColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'richGridRenderer': {
                      'contents': [
                        {
                          'richSectionRenderer': {
                            'content': {
                              'richShelfRenderer': {
                                'contents': [
                                  for (var i = 0; i < 8; i++)
                                    {
                                      'richItemRenderer': {
                                        'content': {
                                          'lockupViewModel': {
                                            'contentId': 'RDCLAKfake$i',
                                            'metadata': {
                                              'lockupMetadataViewModel': {
                                                'title': {
                                                  'content': '官方假的歌單 $i',
                                                },
                                              },
                                            },
                                            'contentImage': {
                                              'collectionThumbnailViewModel': {
                                                'primaryThumbnail': {
                                                  'thumbnailViewModel': {
                                                    'image': {
                                                      'sources': [
                                                        {
                                                          'url':
                                                              'https://i.ytimg.com/vi/official$i/m.jpg',
                                                        },
                                                      ],
                                                    },
                                                  },
                                                },
                                              },
                                            },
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
              },
            ],
          },
        },
      },
      'browse' when body['browseId'] == 'FEmusic_charts' => tab(
        'singleColumnBrowseResultsRenderer',
        [
          {
            'musicCarouselShelfRenderer': {
              'contents': [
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
        ],
      ),
      'browse' when body['browseId'] == 'FEmusic_home' => tab(
        'singleColumnBrowseResultsRenderer',
        [
          {
            'musicCarouselShelfRenderer': {
              'contents': [
                for (var i = 0; i < 6; i++)
                  {
                    'musicTwoRowItemRenderer': {
                      'title': text('YouTube 假的歌單 $i'),
                      'subtitle': text('頻道 $i • 1.2M views'),
                      'navigationEndpoint': {
                        'browseEndpoint': {'browseId': 'VLPLlist$i'},
                      },
                      'thumbnailRenderer': {
                        'musicThumbnailRenderer': {
                          'thumbnail': {
                            'thumbnails': [
                              {'url': 'https://i.ytimg.com/vi/list$i/m.jpg'},
                            ],
                          },
                        },
                      },
                    },
                  },
              ],
            },
          },
        ],
      ),
      'browse' => {
        'header': {
          'playlistHeaderRenderer': {
            'title': text('YouTube 假的歌單'),
            'numVideosText': text('20 videos'),
            'ownerText': text('頻道'),
          },
        },
        ...tab('twoColumnBrowseResultsRenderer', [
          {
            'itemSectionRenderer': {
              'contents': [
                for (var i = 40; i < 60; i++)
                  {
                    'lockupViewModel': {
                      'contentId': _videoId(i),
                      'contentType': 'LOCKUP_CONTENT_TYPE_VIDEO',
                      'contentImage': {
                        'thumbnailViewModel': {
                          'overlays': [
                            {
                              'thumbnailBottomOverlayViewModel': {
                                'badges': [
                                  {
                                    'thumbnailBadgeViewModel': {'text': minute},
                                  },
                                ],
                              },
                            },
                          ],
                        },
                      },
                      'metadata': {
                        'lockupMetadataViewModel': {
                          'title': {'content': title(i)},
                          'metadata': {
                            'contentMetadataViewModel': {
                              'metadataRows': [
                                for (final cell in [
                                  '頻道 $i',
                                  '${i / 10}M views',
                                ])
                                  {
                                    'metadataParts': [
                                      {
                                        'text': {'content': cell},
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
              ],
            },
          },
        ]),
      },
      'player' => _player(int.parse('${body['videoId']}'.substring(4))),
      _ => {
        'contents': {
          'twoColumnWatchNextResults': {
            'results': {
              'results': {
                'contents': [
                  {
                    'videoPrimaryInfoRenderer': {
                      'dateText': {'simpleText': 'Jan 1, 2026'},
                    },
                  },
                ],
              },
            },
          },
        },
      },
    });
  }

  Map<String, Object?> _player(int i) => switch (i) {
    youtubeLive => {
      'playabilityStatus': {'status': 'UNPLAYABLE', 'reason': 'Live'},
      'videoDetails': {'isLiveContent': true},
    },
    youtubePrivate => {
      'playabilityStatus': {'status': 'LOGIN_REQUIRED', 'reason': 'Private'},
    },
    youtubeBlocked => {
      'playabilityStatus': {'status': 'LOGIN_REQUIRED', 'reason': 'A bot?'},
    },
    _ => {
      'playabilityStatus': {'status': 'OK'},
      'streamingData': {
        'adaptiveFormats': [
          {
            'url':
                'https://rr1---sn-example.googlevideo.com/videoplayback'
                '?v=$i&ip=192.0.2.1&expire=4102444800',
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 134695,
            for (final (name, range) in [
              ('initRange', _file.segmentBase.initialization),
              ('indexRange', _file.segmentBase.index),
            ])
              name: {
                'start': '$range'.split('-').first,
                'end': '$range'.split('-').last,
              },
          },
        ],
      },
    },
  };

  /// 主機要在插件宣告的媒體網域裡；[createHttpClient] 都連到這裡。
  static Map<String, Object?> _urls(String cid) {
    String on(String host, [String path = '/audio.m4s']) =>
        'https://$host$path?cid=$cid&deadline=4102444800&upsig=FAKE';
    return switch (int.parse(cid) ~/ 100) {
      undeclared => {
        'baseUrl': on(undeclaredHost),
        'backupUrl': [on('b.$undeclaredHost')],
      },
      undeclaredMain => {
        'baseUrl': on(undeclaredHost),
        'backupUrl': [on(_mediaHost)],
      },
      redirectedAway => {'baseUrl': on(_mediaHost, '/away.m4s')},
      _ => {'baseUrl': on(_mediaHost)},
    };
  }

  /// [anyone] 時不看 Referer 與 User-Agent，像 YouTube 的 CDN。
  Future<void> _audio(HttpRequest request, {bool anyone = false}) async {
    final response = request.response;
    final headers = request.headers;
    // 沒寫結尾的 Range 也是 403，像它的 Akamai。
    final range = RegExp(r'^bytes=(\d+)-(\d+)$')
        .firstMatch(headers.value('range') ?? '');
    if (range == null ||
        !anyone &&
            (headers.value('referer') != 'https://www.bilibili.com' ||
                !(headers.value('user-agent') ?? '').startsWith('Mozilla/'))) {
      response.statusCode = HttpStatus.forbidden;
      return response.close();
    }
    final bytes = _file.bytes;
    final first = int.parse(range[1]!);
    final last = min(int.parse(range[2]!), bytes.length - 1);
    response
      ..statusCode = HttpStatus.partialContent
      ..headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $first-$last/${bytes.length}',
      )
      ..headers.contentType = ContentType('video', 'mp4')
      ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..contentLength = last - first + 1
      ..add(Uint8List.sublistView(bytes, first, last + 1));
    await response.close();
  }

  /// 高 160 的單色 PNG，顏色照 [seed]。
  static Uint8List _cover(int seed, {int width = 160}) {
    const side = 160;
    final color = [seed & 0xff, (seed >> 8) & 0xff, (seed >> 16) & 0xff];
    final rows = BytesBuilder();
    for (var y = 0; y < side; y++) {
      rows.addByte(0);
      for (var x = 0; x < width; x++) {
        rows.add(color);
      }
    }
    final png = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
    void chunk(String type, List<int> body) {
      final data = [...ascii.encode(type), ...body];
      png
        ..add(_uint32(body.length))
        ..add(data)
        ..add(_uint32(_crc32(data)));
    }

    chunk('IHDR', [..._uint32(width), ..._uint32(side), 8, 2, 0, 0, 0]);
    chunk('IDAT', zlib.encode(rows.takeBytes()));
    chunk('IEND', const []);
    return png.takeBytes();
  }

  static List<int> _uint32(int value) => [
    for (var shift = 24; shift >= 0; shift -= 8) (value >> shift) & 0xff,
  ];

  static int _crc32(List<int> data) {
    var crc = 0xffffffff;
    for (final byte in data) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = crc.isOdd ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
      }
    }
    return crc ^ 0xffffffff;
  }
}
