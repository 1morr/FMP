import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// 實跑用的假網易雲，和假 B 站同一個伺服器（`fake_bilibili.dart`，`--fake`）：
/// 搜尋（45 首、三頁）、三張榜、推薦歌單、讀歌單、曲目詳情、播放網址與音訊。
///
/// 每首都有播放網址，只有 [membersOnly]、[trialOnly]、[loginOnly] 照 2026-12-30
/// 實測的形狀拿不到整首：榜與歌單標成播得了的歌，和真的一樣就要播得了。
/// 音訊是無聲的 WAV，網址是 `http`，簽名在路徑裡；沒帶 Referer 與瀏覽器的
/// User-Agent，或 `Range` 沒寫結尾，就回 403。
class FakeNetease {
  FakeNetease({required this.cover});

  static const membersOnly = 3;
  static const trialOnly = 4;
  static const loginOnly = 5;

  /// 假簽名；log 裡不能有它。
  static const signature = 'fakesignature0123456789';

  static const _total = 45;
  static const _firstId = 900000000;
  static const _length = Duration(seconds: 180);

  /// 一張封面圖，照種子換顏色。
  final Uint8List Function(int seed) cover;

  final _audio = _silentWav(_length);

  /// 推薦的第幾張有幾首；其餘是 98 首。每 100 首有一首下架（[_gone]）。
  static const _playlistLengths = {0: 305, 2: 0, 3: 2000, 4: 40, 7: 59};
  static const _firstPlaylist = 7000;

  /// 推薦與讀歌單連不上。
  static bool playlistsDown = false;

  /// 讀歌單時每一頁多等這麼久，看得到載入中的樣子。
  static Duration playlistDelay = Duration.zero;

  static String playlistTitle(int i) => switch (i) {
    0 => '下班回家路上聽的歌，名字故意取得很長，用來看三行放不放得下',
    1 => '短的',
    2 => '空的歌單',
    3 => '兩千首的大歌單',
    4 => '整張都要會員的歌單',
    7 => '現在每一首都聽不到的歌單',
    _ => '假的推薦歌單 $i｜用來看排版',
  };

  static Map<String, Object?> _playlist(int i) => {
    'id': _firstPlaylist + i,
    'name': playlistTitle(i),
    'picUrl': 'http://p1.music.126.net/cover==/list$i.jpg',
    'coverImgUrl': 'http://p1.music.126.net/cover==/list$i.jpg',
    'creator': {'nickname': '假的人 $i'},
    'trackCount': _playlistLengths[i] ?? 98,
    'playCount': 1.2345e7,
  };

  /// 歌單第 [at] 首是哪一首；前五首播得了。
  static int _inPlaylist(int list, int at) => switch (list) {
    4 => 1004 + at * 10,
    7 => at % 3 == 2 ? 1027 + at * 50 : 1004 + at * 10,
    _ when at < 5 => const [0, 1, 2, 6, 7][at],
    _ => 1000 + at,
  };

  static int _onChart(String id, int at) =>
      at < 5 ? _inPlaylist(0, at) : 1000 + at + 200 * (int.parse(id) % 7);

  /// 曲目詳情裡現在播得了的位元率：要付錢的，和每五十首一首沒說原因的，是 0。
  static int _playable(int song) =>
      _song(song)['fee'] != 8 || song % 50 == 27 && song > 1000 ? 0 : 320000;

  static bool _gone(int song) => song > 1000 && song % 100 == 50;

  static bool handles(String host) =>
      host.endsWith('music.163.com') || host.endsWith('music.126.net');

  static String title(int i) => '網易雲的歌 $i 一首標題有點長、用來看排版的歌';

  static Map<String, Object?> _song(int i) => {
    'id': _firstId + i,
    'name': title(i),
    'ar': [
      {'name': '歌手 $i'},
    ],
    'al': {'name': '專輯 $i', 'picUrl': 'http://p1.music.126.net/cover==/$i.jpg'},
    'dt': _length.inMilliseconds,
    // 推薦歌單裡每十首有一首要會員、每五十首有一首要買；第五張整張都要會員。
    'fee': i == membersOnly || i == trialOnly || i % 10 == 4 && i > 1000
        ? 1
        : i % 50 == 7 && i > 1000
        ? 4
        : 8,
    // 中午（UTC）：截圖上的日期在哪個時區看都一樣。
    'publishTime': 1126094400000,
  };

  Future<void> handle(HttpRequest request) async {
    final path = request.uri.path;
    final response = request.response;
    if (path.startsWith('/cover==/')) {
      response.headers.contentType = ContentType('image', 'png');
      response.add(cover(path.hashCode));
      return response.close();
    }
    if (path.endsWith('.wav')) return _media(request);
    final form = Uri.splitQueryString(await utf8.decodeStream(request));
    final reading = path == '/api/v6/playlist/detail' && form['n'] == '0';
    final batch = path == '/api/v3/song/detail' && form['c']!.contains(',');
    if (playlistsDown &&
        (reading || batch || path == '/api/personalized/playlist')) {
      return (await response.detachSocket(writeHeaders: false)).destroy();
    }
    if (batch) await Future<void>.delayed(playlistDelay);
    final list = reading ? int.parse(form['id']!) - _firstPlaylist : 0;
    final body = switch (path) {
      '/api/cloudsearch/pc' => {
        'result': {
          'songCount': _total,
          'songs': [
            for (
              var i = int.parse(form['offset']!);
              i < min(int.parse(form['offset']!) + 20, _total);
              i++
            )
              _song(i),
          ],
        },
      },
      '/api/personalized/playlist' => {
        'result': [for (var i = 0; i < 12; i++) _playlist(i)],
      },
      '/api/v6/playlist/detail' when reading => {
        'playlist': {
          ..._playlist(list),
          'trackIds': [
            for (var at = 0; at < (_playlistLengths[list] ?? 98); at++)
              {'id': _firstId + _inPlaylist(list, at)},
          ],
        },
      },
      '/api/v6/playlist/detail' => {
        // 三張榜的歌錯開；前五首播得了，其餘有要會員、要買、聽不到的。
        'playlist': {
          'tracks': [
            for (var at = 0; at < int.parse(form['n']!); at++)
              _song(_onChart(form['id']!, at)),
          ],
        },
        'privileges': [
          for (var at = 0; at < int.parse(form['n']!); at++)
            {
              'id': _firstId + _onChart(form['id']!, at),
              'pl': _playable(_onChart(form['id']!, at)),
            },
        ],
      },
      '/api/v3/song/detail' => {
        'songs': [
          for (final song in jsonDecode(form['c']!) as List)
            if (!_gone(((song as Map)['id'] as int) - _firstId))
              _song((song['id'] as int) - _firstId),
        ],
        'privileges': [
          for (final song in jsonDecode(form['c']!) as List)
            {
              'id': (song as Map)['id'],
              'pl': _playable((song['id'] as int) - _firstId),
              'toast': false,
            },
        ],
      },
      '/eapi/song/enhance/player/url/v1' => {
        'data': [_stream(_blocks.indexOf(form['params']!.substring(96, 128)))],
      },
      _ => null,
    };
    if (body == null) response.statusCode = HttpStatus.notFound;
    response.headers.contentType = ContentType.json;
    response.add(utf8.encode(jsonEncode({'code': 200, ...?body})));
    await response.close();
  }

  static Map<String, Object?> _stream(int i) =>
      i == membersOnly || i == loginOnly
      ? {'url': null, 'br': 0, 'code': 404, 'expi': 1200, 'fee': 0, 'flag': 4}
      : {
          'url':
              'http://m1.music.126.net/20261230/$signature/${max(i, 0)}.wav'
              '?vuutv=$signature',
          'br': 128000,
          'code': 200,
          'expi': 1200,
          'type': 'wav',
          'flag': 4,
          'freeTrialInfo': i == trialOnly ? {'start': 0, 'end': 30} : null,
        };

  /// 加密後的請求裡第 i 首的那 16 個位元組（十六進位）。AES-ECB 同樣的明文區塊
  /// 出來一樣，而九位數的 id 剛好落在一個區塊裡，不用解密就認得出是哪首。
  /// 只列前幾首，其餘認不出來（-1），都當成播得了。
  static const _blocks = [
    'F88483E8E60D1F6362AF176F45E78C41',
    '3FC221C5FBBC07502032C18EFC8C614C',
    'B7EAD5E31016BDD08B364AE676A077FE',
    'A4615F822239802DD1A238EC1CEC8C4A',
    '618AB74E16D2E4CC9049012C6800CD9E',
    '7717E8C47CCCCCCFC9A7B8F75A1530FC',
    '13C5F87145068EB72989766829B08DF2',
    '78FC69DAA975C72C596D990872C497AA',
  ];

  Future<void> _media(HttpRequest request) async {
    final response = request.response;
    final headers = request.headers;
    final range = RegExp(r'^bytes=(\d+)-(\d+)$')
        .firstMatch(headers.value('range') ?? '');
    if (range == null ||
        headers.value('referer') != 'https://music.163.com/' ||
        !(headers.value('user-agent') ?? '').startsWith('Mozilla/')) {
      response.statusCode = HttpStatus.forbidden;
      return response.close();
    }
    final first = int.parse(range[1]!);
    final last = min(int.parse(range[2]!), _audio.length - 1);
    response
      ..statusCode = HttpStatus.partialContent
      ..headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $first-$last/${_audio.length}',
      )
      ..headers.contentType = ContentType('audio', 'wav')
      ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..contentLength = last - first + 1
      ..add(Uint8List.sublistView(_audio, first, last + 1));
    await response.close();
  }

  /// 16 位元單聲道 16 kHz。
  static Uint8List _silentWav(Duration length) {
    const rate = 16000;
    final size = rate * 2 * length.inSeconds;
    final bytes = Uint8List(44 + size);
    final data = ByteData.sublistView(bytes);
    void tag(int at, String text) => bytes.setAll(at, ascii.encode(text));
    tag(0, 'RIFF');
    data.setUint32(4, 36 + size, Endian.little);
    tag(8, 'WAVEfmt ');
    data
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, rate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little);
    tag(36, 'data');
    data.setUint32(40, size, Endian.little);
    return bytes;
  }
}
