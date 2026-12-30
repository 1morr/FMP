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

  /// 連到別的主機的都改連這裡；本機的（本機轉送、假 CDN）照舊。
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        // 環境變數設了代理時也直連。
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (url, proxyHost, proxyPort) {
          hosts.add(url.host);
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

  Future<void> _handle(HttpRequest request) async {
    final url = request.uri;
    final response = request.response;
    if (FakeNetease.handles(request.headers.host ?? '')) {
      return _netease.handle(request);
    }
    if (url.path == '/audio.m4s') return _audio(request);
    if (url.path == '/away.m4s') {
      return response.redirect(Uri.https(undeclaredHost, '/audio.m4s'));
    }
    if (url.path.startsWith('/bfs/')) {
      response.headers.contentType = ContentType('image', 'png');
      response.add(_cover(url.path.hashCode));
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
      '/x/web-interface/ranking/v2' => {
        'list': [
          for (var i = 20; i < 40; i++)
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

  Future<void> _audio(HttpRequest request) async {
    final response = request.response;
    final headers = request.headers;
    // 沒寫結尾的 Range 也是 403，像它的 Akamai。
    final range = RegExp(r'^bytes=(\d+)-(\d+)$')
        .firstMatch(headers.value('range') ?? '');
    if (range == null ||
        headers.value('referer') != 'https://www.bilibili.com' ||
        !(headers.value('user-agent') ?? '').startsWith('Mozilla/')) {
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

  /// 160×160 的單色 PNG，顏色照 [seed]。
  static Uint8List _cover(int seed) {
    const side = 160;
    final color = [seed & 0xff, (seed >> 8) & 0xff, (seed >> 16) & 0xff];
    final rows = BytesBuilder();
    for (var y = 0; y < side; y++) {
      rows.addByte(0);
      for (var x = 0; x < side; x++) {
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

    chunk('IHDR', [..._uint32(side), ..._uint32(side), 8, 2, 0, 0, 0]);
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
