// 內容照 docs/evidence/060/start/acceptance_test.dart，不為了風格改它。
// ignore_for_file: curly_braces_in_flow_control_structures, prefer_const_constructors

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'acceptance/slice.dart';
import 'acceptance/slice_api.dart';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/fragmented_mp4.dart';
import '../test/support/no_network.dart';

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
  int? cutAfter;
  int? bytesPerSecond;
  Duration apiDelay = Duration.zero;
  SliceTrack get track => SliceTrack(
    id: id,
    title: 'T $id',
    author: 'A',
    duration: Duration(seconds: seconds),
  );
}

class World {
  World._(this._server);
  static Future<World> start(
    List<Song> songs, {
    Duration api = Duration.zero,
  }) async {
    final w = World._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    w.songs = {for (final s in songs) s.id: s};
    w.api = api;
    w._server.listen((r) => unawaited(w._cdn(r).catchError((_) {})));
    w.slice = createSlice(
      SliceEnv(send: w.send, now: () => DateTime.now().add(w.skew)),
    );
    w._sub = w.slice.states.listen((s) {
      w.log.add((w.watch.elapsedMilliseconds, s));
    });
    return w;
  }

  final HttpServer _server;
  late final Map<String, Song> songs;
  late final Slice slice;
  late final StreamSubscription<SliceState> _sub;
  Duration api = Duration.zero;
  Duration skew = Duration.zero;
  final watch = Stopwatch()..start();
  final log = <(int, SliceState)>[];
  final requests = <String>[];
  final cdn = <(String, int, bool)>[]; // id, status, cookie?
  int generation = 0; // 舊代的網址一律過期
  Future<HttpReply> Function(Uri)? searchReply;
  final _open = <Socket>{};

  Future<HttpReply> send(Uri url, Map<String, String> headers) async {
    requests.add('${url.path}?${url.query}');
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
        'backupUrl': <String>[],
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
    final s = await r.response.detachSocket();
    _open.add(s);
    var left = end - start + 1, at = start, sent = 0;
    final chunk = song.bytesPerSecond == null
        ? 64 * 1024
        : song.bytesPerSecond! ~/ 20;
    try {
      while (left > 0) {
        if (gen < generation) break; // 網址失效，連線也斷
        final cut = song.cutAfter;
        if (cut != null && sent >= cut) break;
        final n = left < chunk ? left : chunk;
        s.add(Uint8List.sublistView(body, at, at + n));
        await s.flush();
        at += n;
        left -= n;
        sent += n;
        if (song.bytesPerSecond != null)
          await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    } catch (_) {
    } finally {
      _open.remove(s);
      s.destroy();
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
    await _sub.cancel();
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  installNoNetworkGuard(allowLoopback: true);
  var n = 0;
  void scenario(
    String name,
    List<Song> songs,
    Future<void> Function(World w, List<Song> l) body, {
    Duration api = Duration.zero,
    int seconds = 60,
  }) {
    n++;
    test('S${n.toString().padLeft(2, '0')} $name', () async {
      final w = await World.start(songs, api: api);
      try {
        await body(w, songs);
      } finally {
        await w.close();
      }
    }, timeout: Timeout(Duration(seconds: seconds)));
  }

  Map<String, Object?> hit(
    String bvid,
    String title,
    String dur, {
    String pic = '//i0.hdslb.com/bfs/a.jpg',
  }) => {
    'type': 'video',
    'bvid': bvid,
    'title': title,
    'author': '某人',
    'duration': dur,
    'pic': pic,
    'play': 1,
  };

  scenario('搜尋：文字乾淨、時長、封面', [], (w, _) async {
    w.searchReply = (u) async {
      expect(u.queryParameters['keyword'], '晴天 & 雨');
      return HttpReply(
        200,
        jsonEncode({
          'code': 0,
          'data': {
            'numPages': 1,
            'result': [
              hit(
                'BV1xx411c7mD',
                '<em class="keyword">晴天</em> &amp; It&#39;s &quot;OK&quot; &lt;3',
                '4:16',
              ),
              hit('BV1xx411c7mE', '長', '191:49'),
              hit('BV1xx411c7mF', '更長', '14:23:26'),
              hit('BV1xx411c7mG', '短', '0:09'),
            ],
          },
        }),
      );
    };
    final r = await w.slice.search('晴天 & 雨');
    expect(r.map((t) => t.title).toList(), [
      '晴天 & It\'s "OK" <3',
      '長',
      '更長',
      '短',
    ]);
    expect(r.map((t) => t.duration?.inSeconds).toList(), [
      256,
      11509,
      51806,
      9,
    ]);
    expect(r.first.coverUrl, startsWith('https://i0.hdslb.com/bfs/a.jpg'));
  });
  scenario('搜尋：失敗原因分得出來', [], (w, _) async {
    Future<SliceFailure> kind(Future<HttpReply> Function(Uri) f) async {
      w.searchReply = f;
      try {
        await w.slice.search('x');
      } on SliceException catch (e) {
        return e.failure;
      }
      fail('沒有丟 SliceException');
    }

    expect(
      await kind((_) async => const HttpReply(412, '<html>')),
      SliceFailure.rateLimited,
    );
    expect(
      await kind(
        (_) async => const HttpReply(200, '{"code":-412,"message":"x"}'),
      ),
      SliceFailure.rateLimited,
    );
    expect(
      await kind((_) async => throw const SocketException('down')),
      SliceFailure.network,
    );
    expect(
      await kind((_) async => const HttpReply(200, '<html>oops')),
      SliceFailure.other,
    );
  });
  scenario('播放：出聲、只解析一次、不帶 cookie、不輪詢', [Song('BV1aa411c7a1', 60)], (
    w,
    l,
  ) async {
    final t = w.ms;
    w.play(l);
    await w.sounding(0);
    expect(w.ms - t, lessThan(5000));
    final before = w.requests.length;
    await w.wait(6000);
    expect(l[0].resolves, 1);
    expect(w.requests.length, before);
    expect(w.cdn.any((c) => c.$3), isFalse, reason: 'CDN 收到 cookie');
    near(w.s.duration, 60);
    expect(w.s.position.inSeconds, inInclusiveRange(5, 9));
  });
  scenario(
    '連點：慢的先點、快的後點，播後點的',
    [
      Song('BV1aa411c7b1', 60)..apiDelay = const Duration(milliseconds: 900),
      Song('BV1aa411c7b2', 60),
      Song('BV1aa411c7b3', 60),
    ],
    (w, l) async {
      w.play(l, 0);
      await w.wait(100);
      w.play(l, 2);
      await w.sounding(2);
      await w.wait(3500);
      expect(w.s.index, 2);
      expect(w.s.status, SliceStatus.playing);
      expect(
        w.log
            .where((e) => e.$2.status == SliceStatus.playing)
            .map((e) => e.$2.index)
            .toSet(),
        {2},
      );
    },
  );
  scenario(
    '載入中連按兩次下一首',
    [
      for (final x in ['c1', 'c2', 'c3']) Song('BV1aa411c7$x', 60),
    ],
    (w, l) async {
      w.play(l);
      await w.wait(80);
      unawaited(w.slice.next());
      await w.wait(40);
      unawaited(w.slice.next());
      await w.sounding(2);
      await w.wait(2000);
      expect(w.s.index, 2);
    },
    api: const Duration(milliseconds: 300),
  );
  scenario(
    '載入中按停止就停、按暫停不會自己響，再繼續會播',
    [Song('BV1aa411c7d1', 60), Song('BV1aa411c7d2', 60)],
    (w, l) async {
      w.play(l);
      await w.wait(200);
      unawaited(w.slice.stop());
      await w.wait(3500);
      expect(w.s.status, SliceStatus.idle);
      expect(w.log.any((e) => e.$2.status == SliceStatus.playing), isFalse);
      w.play(l, 1);
      await w.wait(200);
      unawaited(w.slice.pause());
      await w.wait(3500);
      expect(
        w.log.any((e) => e.$2.status == SliceStatus.playing),
        isFalse,
        reason: '暫停後自己響了',
      );
      unawaited(w.slice.resume());
      await w.sounding(1);
    },
    api: const Duration(milliseconds: 400),
  );
  scenario(
    '換歌時不閃上一首的時長，也不顯示 0',
    [
      Song('BV1aa411c7e1', 60),
      Song('BV1aa411c7e2', 30),
      Song('BV1aa411c7e3', 90),
    ],
    (w, l) async {
      w.play(l);
      await w.sounding(0);
      await w.wait(1200);
      unawaited(w.slice.next());
      await w.sounding(1);
      unawaited(w.slice.next());
      await w.sounding(2);
      for (final (_, s) in w.log) {
        if (s.track == null || s.duration == null) continue;
        near(s.duration, l.firstWhere((x) => x.id == s.track!.id).seconds);
      }
      near(w.s.duration, 90);
    },
  );
  scenario(
    'CDN 中途斷線：總時長對、拖得到後面、播得到底',
    [Song('BV1aa411c7f1', 180)..cutAfter = 70000, Song('BV1aa411c7f2', 30)],
    (w, l) async {
      w.play(l);
      await w.sounding(0);
      near(w.s.duration, 180);
      await w.slice.seek(const Duration(seconds: 172));
      await w.sounding(0, from: const Duration(seconds: 172), seconds: 20);
      near(w.s.duration, 180);
      await w.until(() => w.s.index == 1, '接到下一首', seconds: 20);
      await w.sounding(1);
      final last = w.log
          .lastWhere(
            (e) => e.$2.index == 0 && e.$2.status == SliceStatus.playing,
          )
          .$2
          .position;
      expect(last.inSeconds, greaterThanOrEqualTo(177));
    },
    seconds: 90,
  );
  scenario(
    '三小時長片在 3 MB/s 下幾秒內出聲、時長對',
    [Song('BV1aa411c7g1', 10800)..bytesPerSecond = 3000000],
    (w, l) async {
      final t = w.ms;
      w.play(l);
      await w.sounding(0, seconds: 25);
      // ignore: avoid_print
      print('MEASURE long_start_ms ${w.ms - t}');
      expect(w.ms - t, lessThan(5000));
      near(w.s.duration, 10829, 3);
      await w.slice.seek(const Duration(hours: 2));
      await w.sounding(0, from: const Duration(hours: 2), seconds: 15);
    },
  );
  scenario(
    '按下一首幾乎沒有空檔（API 每次 700 ms）',
    [Song('BV1aa411c7h1', 60), Song('BV1aa411c7h2', 60)],
    (w, l) async {
      w.play(l);
      await w.sounding(0);
      await w.wait(5000);
      final t = w.ms;
      unawaited(w.slice.next());
      await w.until(
        () =>
            w.s.index == 1 &&
            w.s.status == SliceStatus.playing &&
            w.s.position > Duration.zero,
        '下一首出聲',
      );
      // ignore: avoid_print
      print('MEASURE next_gap_ms ${w.ms - t}');
      expect(w.ms - t, lessThan(700));
      expect(l[1].resolves, 1);
      await w.sounding(1);
    },
    api: const Duration(milliseconds: 700),
  );
  scenario(
    '自然播完：一次前進一首、空檔小、最後 ended、各解析一次',
    [
      for (final x in ['i1', 'i2', 'i3']) Song('BV1aa411c7$x', 10),
    ],
    (w, l) async {
      w.play(l);
      await w.until(() => w.s.status == SliceStatus.ended, '全部播完', seconds: 50);
      final idx = <int>[];
      for (final (_, s) in w.log) {
        if (s.status == SliceStatus.playing &&
            (idx.isEmpty || idx.last != s.index))
          idx.add(s.index!);
      }
      expect(idx, [0, 1, 2]);
      for (final i in [0, 1]) {
        final a = w.log
            .lastWhere(
              (e) => e.$2.index == i && e.$2.status == SliceStatus.playing,
            )
            .$1;
        final b = w.log
            .firstWhere(
              (e) => e.$2.index == i + 1 && e.$2.status == SliceStatus.playing,
            )
            .$1;
        // ignore: avoid_print
        print('MEASURE auto_gap_ms ${b - a}');
        expect(b - a, lessThan(1200));
      }
      expect(l.map((x) => x.resolves).toList(), [1, 1, 1]);
      await w.wait(1500);
      expect(w.s.status, SliceStatus.ended);
    },
    api: const Duration(milliseconds: 700),
    seconds: 80,
  );
  scenario(
    '暫停到過期再繼續：位置不變、看不到錯誤',
    [Song('BV1aa411c7j1', 120), Song('BV1aa411c7j2', 30)],
    (w, l) async {
      w.play(l);
      await w.sounding(0);
      await w.slice.seek(const Duration(seconds: 60));
      await w.sounding(0, from: const Duration(seconds: 60));
      await w.slice.pause();
      await w.wait(600);
      final p = w.s.position;
      expect(w.s.status, SliceStatus.paused);
      w.expire();
      w.log.clear();
      unawaited(w.slice.resume());
      await w.sounding(0, from: p - const Duration(seconds: 1));
      expect(w.s.position - p, lessThan(const Duration(seconds: 4)));
      expect(w.sawFailed, isFalse);
      expect(
        w.log.every((e) => e.$2.position >= p - const Duration(seconds: 1)),
        isTrue,
        reason: '位置閃回開頭',
      );
      expect(l[0].resolves, lessThanOrEqualTo(2));
    },
  );
  scenario('暫停到過期再拖動：仍暫停，繼續時從新位置', [Song('BV1aa411c7k1', 120)], (w, l) async {
    w.play(l);
    await w.sounding(0);
    await w.slice.pause();
    await w.wait(400);
    w.expire();
    w.log.clear();
    unawaited(w.slice.seek(const Duration(seconds: 80)));
    await w.wait(3500);
    expect(
      w.log.any((e) => e.$2.status == SliceStatus.playing),
      isFalse,
      reason: '自己開始播了',
    );
    expect(w.s.status, SliceStatus.paused);
    expect(w.s.position.inSeconds, inInclusiveRange(79, 81));
    unawaited(w.slice.resume());
    await w.sounding(0, from: const Duration(seconds: 79));
    expect(w.s.position.inSeconds, lessThan(86));
    expect(w.sawFailed, isFalse);
  });
  scenario(
    '播到一半網址失效（沒給期限）：從原位置接著播',
    [
      Song('BV1aa411c7l1', 180, deadline: false)..bytesPerSecond = 30000,
      Song('BV1aa411c7l2', 30),
    ],
    (w, l) async {
      w.play(l);
      await w.sounding(0);
      w.expire(clock: false);
      w.log.clear();
      unawaited(w.slice.seek(const Duration(seconds: 120)));
      await w.sounding(0, from: const Duration(seconds: 119), seconds: 30);
      expect(w.s.position.inSeconds, lessThan(135));
      expect(w.sawFailed, isFalse);
      expect(l[0].resolves, lessThanOrEqualTo(2));
    },
  );
  scenario(
    '輪到下一首時它預先拿的網址已過期',
    [
      Song('BV1aa411c7m1', 60),
      Song('BV1aa411c7m2', 60),
      Song('BV1aa411c7m3', 60),
    ],
    (w, l) async {
      w.play(l);
      await w.sounding(0);
      await w.wait(3500);
      w.expire();
      unawaited(w.slice.next());
      await w.sounding(1);
      await w.wait(1500);
      expect(w.s.index, 1);
      expect(w.sawFailed, isFalse);
      expect(l[1].resolves, lessThanOrEqualTo(3));
    },
  );
  scenario(
    '一首一直 403：重新取得一次後跳下一首',
    [
      Song('BV1aa411c7n1', 60),
      Song('BV1aa411c7n2', 60)..alwaysRefuse = true,
      Song('BV1aa411c7n3', 60),
    ],
    (w, l) async {
      w.play(l, 1);
      await w.sounding(2, seconds: 25);
      expect(l[1].resolves, 2);
    },
  );
  scenario(
    '連續三首播不了停在第三首，不再往後要',
    [for (var i = 0; i < 6; i++) Song('BV1aa411c7o$i', 30, playurlCode: -404)],
    (w, l) async {
      w.play(l);
      await w.until(
        () => w.s.status == SliceStatus.failed && w.s.index == 2,
        '停在第三首',
        seconds: 20,
      );
      await w.wait(2500);
      expect(w.s.index, 2);
      expect(w.s.status, SliceStatus.failed);
      expect(w.s.failure, SliceFailure.notFound);
      expect(l.skip(3).map((x) => x.resolves).fold(0, (a, b) => a + b), 0);
    },
  );
  scenario(
    '中間成功一首就重新算',
    [
      Song('BV1aa411c7p1', 30, playurlCode: -404),
      Song('BV1aa411c7p2', 30, playurlCode: -404),
      Song('BV1aa411c7p3', 10),
      Song('BV1aa411c7p4', 30, playurlCode: -404),
      Song('BV1aa411c7p5', 30, playurlCode: -404),
      Song('BV1aa411c7p6', 30),
    ],
    (w, l) async {
      w.play(l);
      await w.sounding(5, seconds: 35);
    },
  );
  scenario(
    '最後一首播不了：停在它、說明原因',
    [Song('BV1aa411c7q1', 10), Song('BV1aa411c7q2', 30, playurlCode: 62002)],
    (w, l) async {
      w.play(l);
      await w.sounding(0);
      await w.until(
        () => w.s.status == SliceStatus.failed,
        'failed',
        seconds: 25,
      );
      expect(w.s.index, 1);
      expect(w.s.failure, SliceFailure.unavailable);
      await w.wait(1000);
      expect(w.s.status, SliceStatus.failed);
    },
  );
  scenario(
    '快播完時按下一首：只前進一首',
    [
      for (final x in ['r1', 'r2', 'r3'])
        Song('BV1aa411c7$x', x == 'r1' ? 10 : 60),
    ],
    (w, l) async {
      w.play(l);
      await w.until(
        () =>
            w.s.index == 0 &&
            w.s.position >= const Duration(milliseconds: 9400),
        '快播完',
        seconds: 20,
      );
      unawaited(w.slice.next());
      await w.sounding(1);
      await w.wait(2500);
      expect(w.s.index, 1);
    },
  );
  scenario('過期後按繼續又馬上暫停：最後是暫停', [Song('BV1aa411c7s1', 120)], (w, l) async {
    w.play(l);
    await w.sounding(0);
    await w.slice.pause();
    await w.wait(400);
    w.expire();
    w.log.clear();
    unawaited(w.slice.resume());
    await w.wait(150);
    unawaited(w.slice.pause());
    await w.wait(4000);
    expect(w.s.status, SliceStatus.paused);
    unawaited(w.slice.resume());
    await w.sounding(0);
    expect(w.sawFailed, isFalse);
  }, api: const Duration(milliseconds: 400));
  scenario('已是最後一首時按下一首：什麼都不變', [Song('BV1aa411c7t1', 60)], (w, l) async {
    w.play(l);
    await w.sounding(0);
    unawaited(w.slice.next());
    await w.wait(1500);
    expect(w.s.index, 0);
    expect(w.s.status, SliceStatus.playing);
    expect(l[0].resolves, 1);
  });
  scenario(
    '伺服器不給資料：當成壞掉，最後播到下一首',
    [Song('BV1aa411c7u1', 60)..hang = true, Song('BV1aa411c7u2', 60)],
    (w, l) async {
      final t = w.ms;
      w.play(l);
      await w.sounding(1, seconds: 75);
      // ignore: avoid_print
      print('MEASURE hang_recover_ms ${w.ms - t}');
      expect(l[0].resolves, lessThanOrEqualTo(2));
    },
    seconds: 100,
  );
}
