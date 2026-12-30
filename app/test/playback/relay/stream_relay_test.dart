import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/relay/stream_relay.dart';
import 'package:fmp/playback/backends/relay/upstream.dart';

import '../../support/fake_cdn.dart';
import '../../support/fragmented_mp4.dart';
import '../../support/no_network.dart';

/// 本機轉送：播放器連的是真的本機伺服器，CDN 是 [FakeCdn]。
void main() {
  installNoNetworkGuard(allowLoopback: true);

  const timings = RelayTimings(
    answer: Duration(milliseconds: 200),
    retryEvery: Duration(milliseconds: 20),
    giveUp: Duration(milliseconds: 700),
    awayEvery: Duration(milliseconds: 20),
  );
  final file = FragmentedMp4(fragments: 6);
  final start = DateTime.utc(2027, 1, 15, 8);

  late DateTime now;
  late FakeCdn cdn;
  late StreamRelay relay;
  late HttpClient player;
  late List<String> events;
  late int renewals;

  AudioStream stream(String query, {DateTime? expiresAt, FragmentedMp4? of}) =>
      AudioStream(
        url: cdn.url(query),
        headers: const {'Referer': 'https://www.example.com'},
        expiresAt: expiresAt,
        segmentBase: of?.segmentBase,
      );

  StreamRelay newRelay({bool hls = false}) => StreamRelay(
    hls: hls,
    now: () => now,
    timings: timings,
    onEvent: events.add,
  );

  setUp(() async {
    now = start;
    events = [];
    renewals = 0;
    cdn = await FakeCdn.start(file.bytes);
    relay = newRelay();
    player = HttpClient();
  });
  tearDown(() async {
    player.close(force: true);
    await relay.close();
    await cdn.close();
  });

  Future<AudioStream> renew({
    bool refused = false,
    bool denied = false,
  }) async => stream('n=${++renewals}');

  Future<HttpClientResponse> request(Uri url, {String? range}) async {
    final request = await player.getUrl(url);
    if (range != null) request.headers.set('range', range);
    return request.close();
  }

  Future<Uint8List> bytes(HttpClientResponse response) async {
    final out = BytesBuilder(copy: false);
    await response.forEach(out.add);
    return out.takeBytes();
  }

  Future<Uint8List> get(Uri url, {String? range}) async =>
      bytes(await request(url, range: range));

  test('serves the file with ranges, and gives the CDN the stream headers '
      'but the player none of it', () async {
    final relayed = await relay.open(stream('sig=x'));
    expect(relayed.url.host, '127.0.0.1');
    expect('${relayed.url}', isNot(contains('sig')));

    final whole = await request(relayed.url);
    expect(whole.statusCode, 200);
    expect(whole.headers.contentType?.mimeType, 'video/mp4');
    expect(await bytes(whole), file.bytes);
    final part = await request(relayed.url, range: 'bytes=100-199');
    expect(part.statusCode, 206);
    expect(
      part.headers.value('content-range'),
      'bytes 100-199/${file.bytes.length}',
    );
    expect(await bytes(part), file.bytes.sublist(100, 200));
    expect(
      await get(relayed.url, range: 'bytes=-10'),
      file.bytes.sublist(file.bytes.length - 10),
    );
    final past = await request(relayed.url, range: 'bytes=99999999-');
    expect(past.statusCode, 416);
    await past.drain<void>();
    for (final r in cdn.requests) {
      expect(r.headers['referer'], 'https://www.example.com');
    }
  });

  test('asks the CDN for one closed, limited range after another, and the '
      'player gets the whole file', () async {
    // B 站的 Akamai 對沒寫結尾、或一次要太多的請求回 403。
    final big = Uint8List(Upstream.mostAtOnce * 2 + 1000);
    for (var i = 0; i < big.length; i += 997) {
      big[i] = i % 251;
    }
    await cdn.close();
    cdn = await FakeCdn.start(big);
    cdn.behave = (request) {
      final asked = RegExp(r'^bytes=(\d+)-(\d+)$')
          .firstMatch(request.headers.value('range')!);
      final tooMuch =
          asked == null ||
          int.parse(asked[2]!) - int.parse(asked[1]!) >= Upstream.mostAtOnce;
      return CdnReply(status: tooMuch ? HttpStatus.forbidden : null);
    };
    final relayed = await relay.open(stream('a'), renew: renew);

    expect(await get(relayed.url), big);
    expect(cdn.requests, hasLength(3));
    expect(await get(relayed.url, range: 'bytes=5000-'), big.sublist(5000));
    expect(renewals, 0);
    expect(events, isEmpty);
  });

  group('in the middle of the second range', () {
    const most = Upstream.mostAtOnce;
    const brokeAt = most + 20000;
    final big = Uint8List(most * 2 + 50000);
    late bool down;

    /// 主網址第二段給了 20000 個位元組就斷，之後照 [down] 都連不上。
    CdnReply main(HttpRequest request) {
      if (down) return const CdnReply(cutAfter: 0);
      if (!request.headers.value('range')!.startsWith('bytes=$most-')) {
        return const CdnReply();
      }
      down = true;
      return const CdnReply(cutAfter: 20000);
    }

    /// 斷掉之後給得出資料的那些請求：從斷的位元組接，每段照樣有上限。
    void expectGoesOn(Iterable<String> ranges) => expect(ranges, [
      'bytes=$brokeAt-${brokeAt + most - 1}',
      'bytes=${brokeAt + most}-${big.length - 1}',
    ]);

    setUp(() async {
      down = false;
      for (var i = 0; i < big.length; i += 997) {
        big[i] = i % 251;
      }
      await cdn.close();
      cdn = await FakeCdn.start(big);
    });

    test('losing the network and getting it back goes on from the same '
        'byte', () async {
      var lost = 0;
      cdn.behave = main;
      final relayed = await relay.open(
        stream(''),
        renew: ({bool refused = false, bool denied = false}) async {
          lost++;
          throw const NetworkAway();
        },
      );
      final reading = get(relayed.url);
      while (lost < 3) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(relayed.isAway, isTrue);
      final before = cdn.requests.length;
      cdn.behave = (_) => const CdnReply();

      expect(await reading, big);
      expectGoesOn(cdn.requests.skip(before).map((r) => r.range));
      expect(relayed.isAway, isFalse);
    });

    test('a main URL that breaks hands over to the backup at the same '
        'byte', () async {
      cdn.behave = (r) => r.uri.query == 'main' ? main(r) : const CdnReply();
      final relayed = await relay.open(
        AudioStream(url: cdn.url('main'), backupUrls: [cdn.url('b1')]),
        renew: renew,
      );

      expect(await get(relayed.url), big);
      expectGoesOn([
        for (final r in cdn.requests)
          if (r.query == 'b1') r.range,
      ]);
      expect(renewals, 0);
    });
  });

  test('the ranges of one read share a connection', () async {
    final big = Uint8List(Upstream.mostAtOnce * 2 + 1000);
    final ports = <int>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      ports.add(request.connectionInfo!.remotePort);
      final asked = RegExp(r'^bytes=(\d+)-(\d+)$')
          .firstMatch(request.headers.value('range')!)!;
      final first = int.parse(asked[1]!);
      final last = int.parse(asked[2]!).clamp(0, big.length - 1);
      request.response
        ..statusCode = HttpStatus.partialContent
        ..headers.set('content-range', 'bytes $first-$last/${big.length}')
        ..contentLength = last - first + 1
        ..add(Uint8List.sublistView(big, first, last + 1));
      await request.response.close();
    });
    final relayed = await relay.open(
      AudioStream(url: Uri.parse('http://127.0.0.1:${server.port}/a.m4s')),
    );

    expect(await get(relayed.url), hasLength(big.length));
    expect(ports, hasLength(3));
    expect(ports.toSet(), hasLength(1));
  });

  test('only answers the paths it handed out', () async {
    final relayed = await relay.open(stream(''));
    expect(relayed.url.pathSegments.first.length, 32);
    for (final path in ['/', '/audio.m4s', '/${'0' * 32}/audio.m4s']) {
      final response = await request(relayed.url.replace(path: path));
      expect(response.statusCode, 404);
      await response.drain<void>();
    }
    relayed.release();
    expect((await request(relayed.url)).statusCode, 404);
    expect(cdn.requests, isEmpty);
  });

  test('a connection the CDN drops is picked up where it stopped, without '
      'asking for a new stream', () async {
    cdn.behave = (_) => const CdnReply(cutAfter: 20000);
    final relayed = await relay.open(stream(''), renew: renew);
    expect(await get(relayed.url), file.bytes);
    expect(renewals, 0);
    expect(cdn.requests.length, (file.bytes.length / 20000).ceil());
  });

  test('a URL that stops working midway is renewed once and goes on from '
      'the same byte, also for several requests at once', () async {
    var valid = true;
    cdn.behave = (r) {
      if (r.uri.query.startsWith('n=')) return const CdnReply();
      if (!valid) return const CdnReply(status: 403);
      return const CdnReply(cutAfter: 20000);
    };
    final relayed = await relay.open(stream('old'), renew: renew);
    final first = await request(relayed.url);
    valid = false;
    final all = await Future.wait([
      bytes(first),
      get(relayed.url, range: 'bytes=500-'),
      get(relayed.url, range: 'bytes=900-1000'),
    ]);
    expect(all[0], file.bytes);
    expect(all[1], file.bytes.sublist(500));
    expect(all[2], file.bytes.sublist(900, 1001));
    expect(renewals, 1);
    expect(events, ['Renewing the stream: status 403']);
  });

  test('a stream about to expire is renewed before it is used', () async {
    final relayed = await relay.open(
      stream('old', expiresAt: start.add(const Duration(hours: 1))),
      renew: renew,
    );
    await get(relayed.url, range: 'bytes=0-9');
    expect(cdn.requests.last.query, 'old');
    now = start.add(const Duration(minutes: 59));
    await get(relayed.url, range: 'bytes=0-9');
    expect(cdn.requests.last.query, 'n=1');
    expect(cdn.requests.where((r) => r.query == 'old'), hasLength(1));
  });

  test('a clock that is wrong does not make it ask over and over', () async {
    final past = start.subtract(const Duration(days: 1));
    Future<AudioStream> stale({
      bool refused = false,
      bool denied = false,
    }) async {
      renewals++;
      return stream('n', expiresAt: past);
    }

    final relayed = await relay.open(
      stream('old', expiresAt: start.add(const Duration(hours: 1))),
      renew: stale,
    );
    now = start.add(const Duration(hours: 2));
    for (var i = 0; i < 4; i++) {
      await get(relayed.url, range: 'bytes=0-9');
    }
    expect(renewals, 1);
  });

  test('a stream refused after renewing is broken: it says so once, leaves '
      'the player waiting, and asks no more', () async {
    cdn.behave = (_) => const CdnReply(status: 403);
    final relayed = await relay.open(stream('sig=secret'), renew: renew);
    final waiting = get(relayed.url)..ignore();
    final error = await relayed.broken;
    expect(error.category, isA<NetworkError>());
    expect(error.worthReopening, isFalse);
    expect('$error $events', isNot(contains('secret')));
    expect(renewals, 1);
    final asked = cdn.requests.length;
    expect(asked, 2);

    get(relayed.url).ignore();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(cdn.requests, hasLength(asked));
    // 放一陣子再用到，可能網路已經回來了。
    now = now.add(const Duration(seconds: 30));
    expect(relayed.error!.worthReopening, isTrue);
    // 不要了就關掉還掛著的連線。
    relayed.release();
    await expectLater(waiting, throwsA(anything));
  });

  test('a refusal is passed on as such, also when a backup then cannot be '
      'reached', () async {
    final asked = <bool>[];
    cdn.behave = (r) => r.uri.query == 'b1'
        ? const CdnReply(cutAfter: 0)
        : const CdnReply(status: 403);
    final relayed = await relay.open(
      AudioStream(url: cdn.url('main'), backupUrls: [cdn.url('b1')]),
      renew: ({bool refused = false, bool denied = false}) async {
        asked.add(refused);
        return stream('n');
      },
    );
    get(relayed.url).ignore();
    expect((await relayed.broken).refused, isTrue);
    expect(asked, [true]);
  });

  for (final (name, reply, denied) in [
    ('401', const CdnReply(status: 401), true),
    ('403', const CdnReply(status: 403), true),
    ('410', const CdnReply(status: 410), true),
    ('404', const CdnReply(status: 404), false),
    ('400', const CdnReply(status: 400), false),
    (
      'a redirect to a host that is not declared',
      const CdnReply(status: 302, location: 'https://elsewhere.example/a'),
      false,
    ),
  ]) {
    test('$name: refused, and ${denied ? '' : 'not '}denied', () async {
      final asked = <(bool, bool)>[];
      cdn.behave = (_) => reply;
      final relayed = await relay.open(
        stream(''),
        renew: ({bool refused = false, bool denied = false}) async {
          asked.add((refused, denied));
          return stream('n');
        },
      );
      get(relayed.url).ignore();
      expect((await relayed.broken).refused, isTrue);
      expect(asked, [(true, denied)]);
    });
  }

  test('a playlist: refused, and not denied', () async {
    final playlist = await FakeCdn.start(utf8.encode('#EXTM3U\n'));
    addTearDown(playlist.close);
    final asked = <(bool, bool)>[];
    final relayed = await relay.open(
      AudioStream(url: playlist.url()),
      renew: ({bool refused = false, bool denied = false}) async {
        asked.add((refused, denied));
        return AudioStream(url: playlist.url('n'));
      },
    );
    get(relayed.url).ignore();
    await relayed.broken;
    expect(asked, [(true, false)]);
  });

  for (final (name, replacement, status, blocked) in [
    ('the last chance denied too', true, 403, true),
    ('the last chance failing otherwise', true, 404, false),
    ('any other replacement denied too', false, 403, false),
  ]) {
    test('$name is ${blocked ? 'a blocked source' : 'about this track'}, and '
        'nobody is asked again', () async {
      cdn.behave = (r) =>
          CdnReply(status: r.uri.query == 'main' ? 403 : status);
      final relayed = await relay.open(
        stream('main'),
        renew: ({bool refused = false, bool denied = false}) async {
          renewals++;
          return AudioStream(
            url: cdn.url('next'),
            blockedIfRefused: replacement,
          );
        },
      );
      get(relayed.url).ignore();
      expect(
        (await relayed.broken).category,
        blocked ? isA<SourceBlocked>() : isA<NetworkError>(),
      );
      expect(renewals, 1);
    });
  }

  test('denied is about the last URL that was tried: a backup that is another '
      'kind of unusable is not denied', () async {
    final asked = <(bool, bool)>[];
    cdn.behave = (r) => CdnReply(status: r.uri.query == 'b1' ? 404 : 403);
    final relayed = await relay.open(
      AudioStream(url: cdn.url('main'), backupUrls: [cdn.url('b1')]),
      renew: ({bool refused = false, bool denied = false}) async {
        asked.add((refused, denied));
        return stream('n');
      },
    );
    get(relayed.url).ignore();
    await relayed.broken;
    expect(asked, [(true, false)]);
  });

  test('why the source gives no new stream is passed on', () async {
    cdn.behave = (_) => const CdnReply(status: 403);
    final relayed = await relay.open(
      stream(''),
      renew: ({bool refused = false, bool denied = false}) async =>
          throw const NotFound(),
    );
    get(relayed.url).ignore();
    expect((await relayed.broken).category, isA<NotFound>());
  });

  test('a CDN that accepts but never answers is tried again, renewed once, '
      'and given up on', () async {
    cdn.behave = (_) => const CdnReply(hang: true);
    final relayed = await relay.open(stream(''), renew: renew);
    final watch = Stopwatch()..start();
    get(relayed.url).ignore();
    await relayed.broken;
    expect(watch.elapsed, greaterThan(timings.giveUp));
    expect(watch.elapsed, lessThan(timings.giveUp * 3));
    expect(renewals, 1);
  });

  test('a renewed stream that is another file cannot go on, but is worth '
      'opening again', () async {
    cdn.behave = (r) => r.uri.query == 'old'
        ? const CdnReply(cutAfter: 1000)
        : const CdnReply();
    final relayed = await relay.open(
      stream('old', expiresAt: start.add(const Duration(hours: 1)), of: file),
      renew: ({bool refused = false, bool denied = false}) async => stream('n'),
    );
    now = start.add(const Duration(hours: 1));
    get(relayed.url).ignore();
    expect((await relayed.broken).worthReopening, isTrue);
  });

  group('backup URLs', () {
    AudioStream withBackups(int count) => AudioStream(
      url: cdn.url('main'),
      backupUrls: [for (var i = 1; i <= count; i++) cdn.url('b$i')],
    );

    for (final (name, broken) in [
      ('refuses', const CdnReply(status: 403)),
      ('answers nothing', const CdnReply(hang: true)),
      ('drops the connection', const CdnReply(cutAfter: 0)),
    ]) {
      test('a main URL that $name midway: the next one goes on from the same '
          'byte, without asking the source', () async {
        var valid = true;
        cdn.behave = (r) => r.uri.query == 'main'
            ? (valid ? const CdnReply(cutAfter: 20000) : broken)
            : const CdnReply();
        final relayed = await relay.open(withBackups(1), renew: renew);
        final first = await request(relayed.url);
        valid = false;
        expect(await bytes(first), file.bytes);
        expect(cdn.requests.last.query, 'b1');
        expect(cdn.requests.last.range, startsWith('bytes=20000-'));
        expect(renewals, 0);
        expect(events, [startsWith('Switching to a backup URL')]);
      });
    }

    test(
      'each is tried once before the source is asked for a new stream',
      () async {
        cdn.behave = (r) => r.uri.query.startsWith('n=')
            ? const CdnReply()
            : const CdnReply(status: 403);
        final relayed = await relay.open(withBackups(2), renew: renew);
        expect(await get(relayed.url), file.bytes);
        expect(cdn.requests.map((r) => r.query), ['main', 'b1', 'b2', 'n=1']);
        expect(renewals, 1);
      },
    );

    for (final (name, urls) in [
      ('twice', ['b', 'b']),
      ('that is the main one again', ['main', 'main']),
      ('of both kinds', ['b', 'main', 'b']),
    ]) {
      test('a refused backup given $name is tried once, then the source is '
          'asked', () async {
        cdn.behave = (r) => r.uri.query.startsWith('n=')
            ? const CdnReply()
            : const CdnReply(status: 403);
        final relayed = await relay.open(
          AudioStream(
            url: cdn.url('main'),
            backupUrls: [for (final u in urls) cdn.url(u)],
          ),
          renew: renew,
        );
        expect(
          await get(relayed.url).timeout(const Duration(seconds: 2)),
          file.bytes,
        );
        expect(cdn.requests.map((r) => r.query), [
          'main',
          if (urls.contains('b')) 'b',
          'n=1',
        ]);
        expect(renewals, 1);
      });
    }

    test('a backup that is another file is passed over', () async {
      final other = await FakeCdn.start(Uint8List(1234));
      addTearDown(other.close);
      var valid = true;
      cdn.behave = (r) => r.uri.query == 'main' && !valid
          ? const CdnReply(status: 403)
          : CdnReply(cutAfter: valid ? 20000 : null);
      final relayed = await relay.open(
        AudioStream(
          url: cdn.url('main'),
          backupUrls: [other.url('b1'), cdn.url('b2')],
        ),
        renew: renew,
      );
      final first = await request(relayed.url);
      valid = false;
      // 從頭要：第二台給得出這段，只有長度對不上。
      expect(await get(relayed.url), file.bytes);
      expect(await bytes(first), file.bytes);
      expect(other.requests, isNotEmpty);
      expect(renewals, 0);
    });
  });

  group('without a network', () {
    late bool up;
    late int checks;
    setUp(() {
      up = false;
      checks = 0;
    });
    Future<AudioStream> check({
      bool refused = false,
      bool denied = false,
    }) async {
      checks++;
      if (!up) throw const NetworkAway();
      return renew();
    }

    test('it keeps trying past the point where it gives up, without a line per '
        'try, and goes on from the same byte', () async {
      cdn.behave = (_) => const CdnReply(cutAfter: 20000);
      final relayed = await relay.open(stream(''), renew: check);
      final reading = bytes(await request(relayed.url));
      cdn.behave = (_) => const CdnReply(cutAfter: 0);
      await Future<void>.delayed(timings.giveUp * 2);
      expect(relayed.isAway, isTrue);
      expect(relayed.error, isNull);
      expect(checks, greaterThan(5));
      expect(events.length, lessThanOrEqualTo(1));

      cdn.behave = (_) => const CdnReply();
      expect(await reading, file.bytes);
      expect(relayed.isAway, isFalse);
      expect(renewals, 0);
    });

    test('told to give up, it stops trying at once', () async {
      cdn.behave = (_) => const CdnReply(cutAfter: 0);
      final relayed = await relay.open(stream(''), renew: check);
      get(relayed.url).ignore();
      while (!relayed.isAway) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      relayed.giveUp();
      expect((await relayed.broken).networkAway, isTrue);
      final (asked, checked) = (cdn.requests.length, checks);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect((cdn.requests.length, checks), (asked, checked));
      relayed.release();
    });

    test('opening does not wait for it', () async {
      cdn.behave = (_) => const CdnReply(cutAfter: 0);
      await expectLater(
        newRelay(hls: true).open(stream('', of: file), renew: check),
        throwsA(
          isA<AudioBackendError>().having(
            (e) => e.networkAway,
            'networkAway',
            isTrue,
          ),
        ),
      );
    });

    test('checks do not use up the renewals', () async {
      cdn.behave = (r) => r.uri.query.startsWith('n=')
          ? const CdnReply()
          : const CdnReply(cutAfter: 0);
      final relayed = await relay.open(stream(''), renew: check);
      final reading = get(relayed.url);
      while (checks < Upstream.maxRenewals + 2) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      up = true;
      expect(await reading, file.bytes);
      expect(renewals, 1);
    });
  });

  test('reads no more from the CDN than the player takes', () async {
    const size = 64 * 1024 * 1024;
    final big = await FakeCdn.start(Uint8List(size));
    addTearDown(big.close);
    final relayed = await relay.open(AudioStream(url: big.url()));
    final response = await request(relayed.url);
    final reading = StreamIterator(response);
    expect(await reading.moveNext(), isTrue);
    // 播放器讀了一塊就不讀了。先等各層的緩衝填滿：送出的量連續兩次不變；機器
    // 忙時填得慢，等固定時間會太早。一直沒停下來就是整個檔都要了。
    var sent = big.sent;
    for (var still = 0; still < 2;) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      still = big.sent == sent ? still + 1 : 0;
      sent = big.sent;
      if (sent >= size) break;
    }
    expect(sent, lessThan(size ~/ 2));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(big.sent, sent);
    // 走了就不再要。
    await reading.cancel();
    player.close(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(big.sent, lessThan(size ~/ 2));
    expect(big.requests, hasLength(1));
  });

  group('HLS', () {
    setUp(() => relay = newRelay(hls: true));

    test('reads the length from the index and serves the parts of the '
        'file', () async {
      final relayed = await relay.open(stream('', of: file));
      expect(
        (relayed.duration! - file.duration).abs(),
        lessThan(const Duration(milliseconds: 1)),
      );
      expect(relayed.url.path, endsWith('/index.m3u8'));

      final playlist = utf8.decode(await get(relayed.url));
      expect(playlist, isNot(contains('http')));
      final parts = [
        await get(relayed.url.resolve('init.mp4')),
        for (final line in playlist.split('\n'))
          if (line.endsWith('.m4s')) await get(relayed.url.resolve(line)),
      ];
      expect(parts, hasLength(7));
      final index = file.segmentBase.index;
      expect(parts.expand((p) => p), [
        ...file.bytes.sublist(0, index.first),
        ...file.bytes.sublist(index.last + 1),
      ]);
      expect((await request(relayed.url.resolve('6.m4s'))).statusCode, 404);
    });

    test('an index it cannot read plays the file as it is', () async {
      final relayed = await relay.open(
        AudioStream(
          url: cdn.url(),
          segmentBase: const SegmentBase(
            initialization: ByteRange(0, 9),
            index: ByteRange(10, 99),
          ),
        ),
      );
      expect(relayed.duration, isNull);
      expect(await get(relayed.url), file.bytes);
      expect(events.single, startsWith('Playing the stream without HLS'));
    });

    test('a refused index fails to open after one renewal', () async {
      cdn.behave = (_) => const CdnReply(status: 403);
      await expectLater(
        relay.open(
          stream('', of: file),
          renew: ({bool refused = false, bool denied = false}) async {
            renewals++;
            return stream('n', of: file);
          },
        ),
        throwsA(
          isA<AudioBackendError>().having(
            (e) => e.worthReopening,
            'worthReopening',
            isFalse,
          ),
        ),
      );
      expect(renewals, 1);
    });
  });

  test('when the system took the listening socket away, it listens again '
      'and the URLs it gave out still work', () async {
    final relayed = await relay.open(stream(''));
    final url = relayed.url;
    expect(await relay.listen(), isTrue);
    expect(events, isEmpty);

    await relay.breakForTest();
    await expectLater(get(url), throwsA(isA<SocketException>()));
    expect(await relay.listen(), isTrue);
    expect(relayed.url, url);
    expect(await get(url), file.bytes);
    expect(events, ['The local relay stopped listening; opening it again']);
  });

  test('when its port is taken meanwhile, it says the old URLs are gone and '
      'gives new ones', () async {
    final relayed = await relay.open(stream(''));
    final old = relayed.url;
    await relay.breakForTest();
    final thief = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      old.port,
    );
    addTearDown(thief.close);

    expect(await relay.listen(), isFalse);
    expect(relayed.url.port, isNot(old.port));
    expect(await get(relayed.url), file.bytes);
  });

  test('two checks at once on a dead socket both say the URLs still work, and '
      'no spare server holds the port', () async {
    final relayed = await relay.open(stream(''));
    final url = relayed.url;
    await relay.breakForTest();

    // 第二次探活的「連不上」扣著，等第一次重開完才交給它：兩次重疊的那幾毫秒。
    final firstDone = Completer<void>();
    var probes = 0;
    final outside = Zone.current;
    final results = await IOOverrides.runZoned(
      () {
        final first = relay.listen();
        final second = relay.listen();
        unawaited(first.whenComplete(firstDone.complete));
        return Future.wait([first, second]);
      },
      socketConnect:
          (host, port, {sourceAddress, sourcePort = 0, timeout}) async {
            final late = ++probes == 2;
            final connecting = outside.run(
              () => Socket.connect(host, port, timeout: timeout),
            );
            try {
              return await connecting;
            } finally {
              if (late) await firstDone.future;
            }
          },
    );

    final samePort = relayed.url.port == url.port;
    await relay.close();
    var portFree = true;
    try {
      await (await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        url.port,
      )).close();
    } on SocketException {
      portFree = false;
    }
    expect(
      {'results': results, 'samePort': samePort, 'portFree': portFree},
      {
        'results': [true, true],
        'samePort': true,
        'portFree': true,
      },
    );
  });
}
