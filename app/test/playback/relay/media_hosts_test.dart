import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/host_patterns.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/relay/stream_relay.dart';
import 'package:fmp/playback/backends/relay/upstream.dart';

import '../../support/fake_cdn.dart';
import '../../support/fragmented_mp4.dart';
import '../../support/no_network.dart';

/// 轉送只連插件宣告的媒體主機：第一次連線、備用網址、每一次轉址與換來的新網址，
/// 也不把清單交給播放器。宣告過的 CDN 是 `127.0.0.1`，沒宣告的是 `localhost`：
/// 同一台機器，連過去就數得到。
void main() {
  installNoNetworkGuard(allowLoopback: true);

  const timings = RelayTimings(
    answer: Duration(milliseconds: 500),
    retryEvery: Duration(milliseconds: 20),
    giveUp: Duration(milliseconds: 700),
  );
  const declared = MediaHosts(HostPatterns.none, loopback: true);
  final file = FragmentedMp4(fragments: 6);

  late FakeCdn cdn;
  late FakeCdn undeclared;
  late HttpClient player;
  late List<String> events;
  final relays = <StreamRelay>[];

  setUp(() async {
    events = [];
    cdn = await FakeCdn.start(file.bytes);
    undeclared = await FakeCdn.start(file.bytes);
    player = HttpClient();
  });
  tearDown(() async {
    player.close(force: true);
    for (final relay in relays) {
      await relay.close();
    }
    relays.clear();
    await cdn.close();
    await undeclared.close();
  });

  Uri elsewhere([String query = '']) =>
      undeclared.url(query).replace(host: 'localhost');

  AudioStream stream(
    Uri url, {
    List<Uri> backups = const [],
    SegmentBase? segmentBase,
    MediaHosts? mediaHosts = declared,
  }) => AudioStream(
    url: url,
    backupUrls: backups,
    headers: const {'Referer': 'https://www.example.com'},
    segmentBase: segmentBase,
    mediaHosts: mediaHosts,
  );

  Future<RelayedStream> open(
    AudioStream stream, {
    bool hls = false,
    RenewStream? renew,
  }) {
    final relay = StreamRelay(hls: hls, timings: timings, onEvent: events.add);
    relays.add(relay);
    return relay.open(stream, renew: renew);
  }

  Future<Uint8List> get(Uri url) async {
    final response = await (await player.getUrl(url)).close();
    final out = BytesBuilder(copy: false);
    await response.forEach(out.add);
    return out.takeBytes();
  }

  Matcher unplayable = isA<AudioBackendError>()
      .having((e) => e.category, 'category', isA<Unsupported>())
      .having((e) => e.worthReopening, 'worthReopening', isFalse);

  CdnReply redirect(Uri to, [int status = 302]) =>
      CdnReply(status: status, location: '$to');

  Future<void> expectBlocked(AudioStream stream, {RenewStream? renew}) async {
    final relayed = await open(stream, renew: renew);
    get(relayed.url).ignore();
    expect(await relayed.broken, unplayable);
    expect(undeclared.requests, isEmpty);
    expect(events, contains(startsWith('Blocked http://localhost')));
    expect(events.join(), isNot(contains('FAKE')));
  }

  test('a redirect to a declared host is followed with the headers', () async {
    cdn.behave = (r) =>
        r.uri.query == 'moved' ? const CdnReply() : redirect(cdn.url('moved'));
    final relayed = await open(stream(cdn.url('start')));
    expect(await get(relayed.url), file.bytes);
    expect(cdn.requests.last.query, 'moved');
    expect(cdn.requests.last.headers['referer'], 'https://www.example.com');
  });

  test('a relative redirect is followed', () async {
    cdn.behave = (r) => r.uri.query == 'moved'
        ? const CdnReply()
        : const CdnReply(status: 302, location: '/a.m4s?moved');
    final relayed = await open(stream(cdn.url('start')));
    expect(await get(relayed.url), file.bytes);
  });

  for (final status in [301, 302, 303, 307, 308]) {
    test('a $status to an undeclared host is not followed', () async {
      cdn.behave = (_) => redirect(elsewhere('sig=FAKE'), status);
      await expectBlocked(stream(cdn.url()));
    });
  }

  test('nor is one a few redirects later', () async {
    cdn.behave = (r) => switch (r.uri.query) {
      '3' => redirect(elsewhere()),
      final q => redirect(cdn.url('${(int.tryParse(q) ?? 0) + 1}')),
    };
    await expectBlocked(stream(cdn.url()));
    expect(cdn.requests, hasLength(4));
  });

  test('redirects without end stop', () async {
    cdn.behave = (_) => redirect(cdn.url('again'));
    final relayed = await open(stream(cdn.url()));
    get(relayed.url).ignore();
    await relayed.broken;
    expect(cdn.requests, hasLength(Upstream.maxRedirects + 1));
  });

  test('an undeclared main or backup url is never connected to', () async {
    await expectBlocked(stream(elsewhere('m'), backups: [elsewhere('b')]));
  });

  test('a blocked redirect hands over to the backup', () async {
    cdn.behave = (r) =>
        r.uri.query == 'b' ? const CdnReply() : redirect(elsewhere());
    final relayed = await open(stream(cdn.url(), backups: [cdn.url('b')]));
    expect(await get(relayed.url), file.bytes);
    expect(undeclared.requests, isEmpty);
  });

  test('a renewed stream is checked too', () async {
    cdn.behave = (_) => const CdnReply(status: 403);
    var renewals = 0;
    await expectBlocked(
      stream(cdn.url()),
      renew: ({bool refused = false, bool denied = false}) async {
        renewals++;
        return stream(elsewhere());
      },
    );
    expect(renewals, 1);
  });

  test('a stream without declared hosts follows no redirect', () async {
    cdn.behave = (r) =>
        r.uri.query == 'moved' ? const CdnReply() : redirect(cdn.url('moved'));
    final relayed = await open(stream(cdn.url(), mediaHosts: null));
    get(relayed.url).ignore();
    expect(await relayed.broken, unplayable);
    expect(cdn.requests, hasLength(1));
  });

  group('HLS on Apple platforms', () {
    test('the index is not read from an undeclared host', () async {
      cdn.behave = (_) => redirect(elsewhere());
      await expectLater(
        open(stream(cdn.url(), segmentBase: file.segmentBase), hls: true),
        throwsA(unplayable),
      );
      expect(undeclared.requests, isEmpty);
    });

    test('every url in the playlist is on this relay', () async {
      final relayed = await open(
        stream(cdn.url(), segmentBase: file.segmentBase),
        hls: true,
      );
      final lines = const LineSplitter().convert(
        utf8.decode(await get(relayed.url)),
      );
      final urls = [
        for (final line in lines)
          if (!line.startsWith('#'))
            line
          else if (RegExp('URI="([^"]*)"').firstMatch(line) case final m?)
            m[1]!,
      ];
      expect(urls, hasLength(7));
      for (final url in urls) {
        expect(relayed.url.resolve(url).origin, relayed.url.origin);
        expect(Uri.parse(url).hasAuthority, isFalse);
      }
    });

    test('a segment that is redirected away is not fetched', () async {
      final relayed = await open(
        stream(cdn.url(), segmentBase: file.segmentBase),
        hls: true,
      );
      cdn.behave = (_) => redirect(elsewhere());
      get(relayed.url.resolve('0.m4s')).ignore();
      expect(await relayed.broken, unplayable);
      expect(undeclared.requests, isEmpty);
    });
  });

  for (final (name, content) in [
    ('an HLS playlist', '#EXTM3U\nhttps://evil.example/a.ts\n'),
    ('one behind a byte order mark', '\uFEFF#EXTM3U\n'),
    ('one behind blank lines', '\r\n #EXTM3U\n'),
    ('a DASH manifest', '<?xml version="1.0"?><MPD/>'),
    ('a PLS playlist', '[playlist]\nFile1=https://evil.example/a\n'),
  ]) {
    test('$name does not reach the player, whatever its type says', () async {
      // FakeCdn 說它是 video/mp4。
      final playlist = await FakeCdn.start(utf8.encode(content));
      addTearDown(playlist.close);
      final relayed = await open(stream(playlist.url()));
      final got = <int>[];
      player
          .getUrl(relayed.url)
          .then((r) => r.close())
          .then((r) => r.forEach(got.addAll))
          .ignore();
      expect(await relayed.broken, unplayable);
      expect(got, isEmpty);
    });
  }

  for (final hls in [false, true]) {
    test('a main url that answers with a playlist hands over to the backup'
        '${hls ? ', with HLS' : ''}', () async {
      final playlist = await FakeCdn.start(utf8.encode('#EXTM3U\n'));
      addTearDown(playlist.close);
      final relayed = await open(
        stream(
          playlist.url(),
          backups: [cdn.url('b')],
          segmentBase: file.segmentBase,
        ),
        hls: hls,
      );
      if (hls) {
        final init = file.segmentBase.initialization;
        expect(
          await get(relayed.url.resolve('init.mp4')),
          file.bytes.sublist(init.first, init.last + 1),
        );
      } else {
        final response = await (await player.getUrl(relayed.url)).close();
        expect(response.contentLength, file.bytes.length);
        final got = BytesBuilder(copy: false);
        await response.forEach(got.add);
        expect(got.takeBytes(), file.bytes);
      }
      expect(relayed.error, isNull);
    });
  }

  for (final bom in [
    [0xFF, 0xFE],
    [0xFE, 0xFF],
  ]) {
    test('a UTF-16 manifest starting with $bom is refused', () async {
      final manifest = await FakeCdn.start(
        Uint8List.fromList([...bom, 0x3C, 0, 0x4D, 0]),
      );
      addTearDown(manifest.close);
      final relayed = await open(stream(manifest.url()));
      get(relayed.url).ignore();
      expect(await relayed.broken, unplayable);
    });
  }

  test('an MP3 frame is not taken for text', () async {
    final body = Uint8List.fromList([0xFF, 0xFB, 0x90, 0, 1, 2, 3]);
    final mp3 = await FakeCdn.start(body);
    addTearDown(mp3.close);
    expect(await get((await open(stream(mp3.url()))).url), body);
  });
}
