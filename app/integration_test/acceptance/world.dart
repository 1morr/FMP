// 內容照 docs/evidence/060/start/acceptance_test.dart，不為了風格改它。
// ignore_for_file: curly_braces_in_flow_control_structures, prefer_const_constructors

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/playback/network_check.dart';

import '../../test/support/fragmented_mp4.dart';
import 'slice.dart';
import 'slice_api.dart';

/// 斷網的樣子：連線馬上被拒，或連得上卻再也沒有回應（隧道裡）。
enum Outage { refused, silent }

/// 一首假曲目在假 B 站上的樣子。
class Song {
  Song(this.id, this.seconds, {this.playurlCode = 0, this.deadline = true})
    : file = FragmentedMp4(fragments: seconds ~/ 5);
  final String id;
  final int seconds;
  final int playurlCode;
  final bool deadline;
  final FragmentedMp4 file;
  int resolves = 0;
  bool alwaysRefuse = false;
  bool hang = false;

  /// 主網址連不上；[backup] 是音源另外給不給備用網址，[backupDown] 是它也連不上。
  bool mainDown = false;
  bool backup = false;
  bool backupDown = false;
  int? cutAfter;
  int? bytesPerSecond;

  /// 設了就是先一次給得出這麼多，用完才照 [bytesPerSecond]（所有連線合計），閒著
  /// 會慢慢存回來：開播快，播放器手上又不會有一整首。
  int? burst;
  double _tokens = 0;
  int _filledAt = -1000000;

  /// 網路回來後一次給得出這麼多，夠播放器開檔再跳到中間。
  static const _onceBack = 90000;

  /// 等到給得出 [bytes] 就扣掉；等的時候對方走了（[gone]）回傳 false、不扣。
  Future<bool> take(
    int bytes,
    int Function() ms, {
    required bool Function() gone,
  }) async {
    while (true) {
      if (gone()) return false;
      if (_tokens < burst!) {
        _tokens = min(
          burst!.toDouble(),
          _tokens + (ms() - _filledAt) * bytesPerSecond! / 1000,
        );
      }
      _filledAt = ms();
      if (_tokens >= bytes) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    _tokens -= bytes;
    return true;
  }

  /// 對方丟掉一條給過 [bytes] 的連線：還回去。真的網路不會因為播放器放棄了一條，就
  /// 讓下一條變慢；留著的連線照樣受限，播放器手上不會因此多出來。
  void giveBack(int bytes) =>
      _tokens = min(_onceBack.toDouble(), _tokens + bytes);

  Duration apiDelay = Duration.zero;
  SliceTrack get track => SliceTrack(
    id: id,
    title: 'T $id',
    author: 'A',
    duration: Duration(seconds: seconds),
  );
}

class World implements NetworkCheck {
  World._(this._server);
  static Future<World> start(
    List<Song> songs, {
    Duration api = Duration.zero,
  }) async {
    final w = await serve(songs);
    w.api = api;
    w.slice = createSlice(
      SliceEnv(send: w.send, now: () => DateTime.now().add(w.skew)),
      network: w,
    );
    w._sub = w.slice.states.listen((s) {
      w.log.add((w.watch.elapsedMilliseconds, s));
    });
    return w;
  }

  /// 只開假的音源與 CDN；播放由呼叫的人自己組（實跑開整個 App 時）。
  static Future<World> serve(List<Song> songs) async {
    final w = World._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    w.songs = {for (final s in songs) s.id: s};
    w._server.listen((r) => unawaited(w._cdn(r).catchError((_) {})));
    return w;
  }

  final HttpServer _server;
  late final Map<String, Song> songs;
  late final Slice slice;
  StreamSubscription<SliceState>? _sub;
  Duration api = Duration.zero;
  Duration skew = Duration.zero;
  final watch = Stopwatch()..start();
  final log = <(int, SliceState)>[];
  final requests = <String>[];
  final requestedAt = <int>[]; // 每個 API 請求的時間（毫秒）
  Outage? cdnOutage;
  Outage? apiOutage;
  final cdn = <(String, int, bool)>[]; // id, status, cookie?
  int generation = 0; // 舊代的網址一律過期
  Future<HttpReply> Function(Uri)? searchReply;
  final _open = <Socket>{};

  Future<HttpReply> send(Uri url, Map<String, String> headers) async {
    requests.add('${url.path}?${url.query}');
    requestedAt.add(ms);
    switch (apiOutage) {
      case null:
        break;
      case Outage.refused:
        throw const SocketException('down');
      case Outage.silent:
        // 宿主網路的連線逾時（15 秒）。中途恢復也救不回這一條。
        await Future<void>.delayed(const Duration(seconds: 15));
        throw const SocketException('connecting timed out');
    }
    if (searchReply != null && url.path.contains('search'))
      return searchReply!(url);
    final song = songs[url.queryParameters['bvid']];
    await Future<void>.delayed(api + (song?.apiDelay ?? Duration.zero));
    HttpReply ok(Object? d) => HttpReply(
      200,
      jsonEncode({'code': 0, 'message': '0', 'data': d}),
      headers: const {'content-type': 'application/json'},
    );
    if (song == null)
      return HttpReply(200, jsonEncode({'code': -404, 'message': 'x'}));
    if (url.path == '/x/player/pagelist') {
      return ok([
        {
          'cid': song.id.hashCode.abs() % 100000 + 1,
          'page': 1,
          'part': 'p',
          'duration': song.seconds,
        },
      ]);
    }
    if (url.path == '/x/player/playurl') {
      song.resolves++;
      if (song.playurlCode != 0)
        return HttpReply(
          200,
          jsonEncode({'code': song.playurlCode, 'message': 'x'}),
        );
      final now = DateTime.now().add(skew).millisecondsSinceEpoch ~/ 1000;
      final q =
          '${song.deadline ? 'deadline=${now + 7200}&' : ''}gen=$generation&n=${song.resolves}&upsig=FAKE';
      final seg = song.file.segmentBase;
      Map<String, Object?> track(int id, int bw, String name) => {
        'id': id,
        'baseUrl': 'http://127.0.0.1:${_server.port}/$name.m4s?$q',
        'base_url': 'http://127.0.0.1:${_server.port}/$name.m4s?$q',
        'backupUrl': [
          if (song.backup)
            'http://127.0.0.1:${_server.port}/$name.m4s?$q&backup=1',
        ],
        'bandwidth': bw,
        'mimeType': 'audio/mp4',
        'codecs': 'mp4a.40.2',
        'SegmentBase': {
          'Initialization': '${seg.initialization}',
          'indexRange': '${seg.index}',
        },
      };
      return ok({
        'dash': {
          'audio': [
            track(30216, 60000, 'low-${song.id}'),
            track(30280, 134695, song.id),
          ],
        },
      });
    }
    return HttpReply(404, '');
  }

  Future<void> _cdn(HttpRequest r) async {
    final id = r.uri.pathSegments.last
        .replaceAll('.m4s', '')
        .replaceAll('low-', '');
    final song = songs[id];
    final backup = r.uri.queryParameters['backup'] == '1';
    if (cdnOutage == Outage.refused ||
        song != null && (backup ? song.backupDown : song.mainDown)) {
      (await r.response.detachSocket(writeHeaders: false)).destroy();
      return;
    }
    if (cdnOutage == Outage.silent) {
      _open.add(await r.response.detachSocket(writeHeaders: false));
      return;
    }
    void done(int s) => cdn.add((id, s, r.headers.value('cookie') != null));
    final ua = r.headers.value('user-agent') ?? '';
    final bad =
        song == null ||
        song.alwaysRefuse ||
        int.parse(r.uri.queryParameters['gen']!) < generation ||
        r.headers.value('referer') != 'https://www.bilibili.com' ||
        !ua.startsWith('Mozilla/');
    if (bad) {
      r.response.statusCode = 403;
      done(403);
      await r.response.close();
      return;
    }
    if (song.hang) {
      done(0);
      _open.add(await r.response.detachSocket(writeHeaders: false));
      return;
    }
    final body = song.file.bytes;
    var start = 0, end = body.length - 1;
    final m = RegExp(r'^bytes=(\d*)-(\d*)$')
        .firstMatch(r.headers.value('range') ?? '');
    if (m != null) {
      if (m[1]!.isNotEmpty) {
        start = int.parse(m[1]!);
        if (m[2]!.isNotEmpty && int.parse(m[2]!) < end) end = int.parse(m[2]!);
      } else {
        start = body.length - int.parse(m[2]!);
      }
      if (start > end) {
        r.response.statusCode = 416;
        done(416);
        await r.response.close();
        return;
      }
      r.response.statusCode = 206;
      r.response.headers.set(
        'content-range',
        'bytes $start-$end/${body.length}',
      );
    }
    r.response.headers
      ..set('accept-ranges', 'bytes')
      ..set('content-type', 'video/mp4')
      ..contentLength = end - start + 1;
    done(r.response.statusCode);
    if (r.method == 'HEAD') {
      await r.response.close();
      return;
    }
    final gen = generation;
    var stuck = false;
    final s = await r.response.detachSocket();
    _open.add(s);
    var gone = false;
    void leave([Object? _]) => gone = true;
    s.listen((_) {}, onDone: leave, onError: leave);
    final sinceBack = _backs;
    var left = end - start + 1, at = start, sent = 0;
    final chunk = song.burst != null
        ? 1024
        : song.bytesPerSecond == null
        ? 64 * 1024
        : song.bytesPerSecond! ~/ 20;
    try {
      while (left > 0) {
        if (gen < generation) break; // 網址失效，連線也斷
        if (backup ? song.backupDown : song.mainDown) break;
        if (cdnOutage == Outage.refused) break;
        if (cdnOutage == Outage.silent) {
          // 斷掉的連線之後也不會自己活過來。
          _open.add(s);
          stuck = true;
          return;
        }
        final cut = song.cutAfter;
        if (cut != null && sent >= cut) break;
        final n = left < chunk ? left : chunk;
        if (song.burst != null &&
            !await song.take(n, () => ms, gone: () => gone)) {
          break;
        }
        s.add(Uint8List.sublistView(body, at, at + n));
        await s.flush();
        at += n;
        left -= n;
        sent += n;
        if (song.bytesPerSecond != null && song.burst == null)
          await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    } catch (_) {
      gone = true;
    } finally {
      // 只還網路回來之後才開的：斷網前要照原本的額度，手上的才播得完。
      if (gone && left > 0 && sinceBack > 0 && sinceBack == _backs) {
        song.giveBack(sent);
      }
      if (!stuck) {
        _open.remove(s);
        s.destroy();
      }
    }
  }

  /// 真的 [NetworkCheck] 只連 https；假的音源在不在由情境說。
  @override
  Future<bool> reaches(String host) async {
    checks++;
    if (apiOutage == Outage.silent) {
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    return apiOutage == null;
  }

  int checks = 0;

  /// CDN 斷線；[api] 時音源也一起斷（整個沒網路）。
  void disconnect(Outage how, {bool api = true}) {
    cdnOutage = how;
    if (api) apiOutage = how;
  }

  /// 網路回來過幾次。
  int _backs = 0;

  /// 網路回來；[Song.burst] 的那首先給得出 [Song._onceBack]，播放器丟掉的連線不算
  /// （[Song.giveBack]）：ExoPlayer 從開頭開檔，跳到中間時常常另開一條。
  void reconnect() {
    _backs++;
    cdnOutage = apiOutage = null;
    for (final song in songs.values) {
      song._tokens = Song._onceBack.toDouble();
    }
  }

  /// 之前給的網址全部失效，時鐘往前 3 小時。
  void expire({bool clock = true}) {
    generation++;
    if (clock) skew += const Duration(hours: 3);
  }

  SliceState get s => slice.state;
  int get ms => watch.elapsedMilliseconds;
  Future<void> until(
    bool Function() ok,
    String what, {
    int seconds = 12,
  }) async {
    final end = ms + seconds * 1000;
    while (!ok()) {
      if (ms > end)
        fail(
          '等不到：$what；現在 $s；最近 ${log.reversed.take(6).toList().reversed.map((e) => '${e.$1}:${e.$2}').join(' | ')}',
        );
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> wait(int milliseconds) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  /// 第 [i] 首真的在出聲：playing 而且位置在前進。
  Future<void> sounding(int i, {int seconds = 12, Duration? from}) async {
    await until(
      () =>
          s.status == SliceStatus.playing &&
          s.index == i &&
          (from == null || s.position >= from),
      '第 $i 首出聲${from == null ? '' : ' 於 $from'}',
      seconds: seconds,
    );
    final p = s.position;
    await until(
      () =>
          s.status == SliceStatus.playing &&
          s.index == i &&
          s.position > p + const Duration(milliseconds: 250),
      '第 $i 首位置前進',
      seconds: 6,
    );
  }

  bool get sawFailed => log.any((e) => e.$2.status == SliceStatus.failed);
  void play(List<Song> l, [int i = 0]) =>
      unawaited(slice.playAll([for (final x in l) x.track], index: i));
  Future<void> close() async {
    try {
      await slice.dispose().timeout(const Duration(seconds: 5));
    } catch (_) {}
    await _sub?.cancel();
    for (final s in _open.toList()) {
      s.destroy();
    }
    await _server.close(force: true);
  }
}

void near(Duration? d, int seconds, [double tol = 1.5]) {
  expect(d, isNotNull);
  expect(
    (d!.inMilliseconds / 1000 - seconds).abs(),
    lessThan(tol),
    reason: '$d 應約 ${seconds}s',
  );
}
