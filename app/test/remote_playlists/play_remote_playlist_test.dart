import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';

import '../support/fake_audio_backend.dart';
import '../support/fake_http.dart';
import '../support/fjs.dart';

/// 整份播一張遠端歌單：讀歌單、佇列、播放接在一起。插件跑在真的引擎裡，音訊
/// 後端是假的，零聯網。歌單 `p` 有三頁：ab、cd、ef。
void main() {
  late Directory logDir;
  late Log log;
  late PluginHost host;
  late ProviderContainer container;
  late List<String> asked;
  late Map<String, FutureOr<FakeResponse> Function()> respond;

  const p = RemotePlaylistRef(pluginId: 'songs', playlistId: 'p');

  FakeResponse page(String ids, {bool first = false, String? next}) =>
      FakeResponse.json({
        if (first) 'playlist': {'id': 'p', 'title': 'P', 'trackCount': 6},
        'tracks': [
          // 大寫的要會員。
          for (final id in ids.split(''))
            {
              'id': id,
              'title': id,
              'author': '',
              if (id != id.toLowerCase()) 'access': 'membership',
            },
        ],
        'nextPageToken': ?next,
      });

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_play_list_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    asked = [];
    respond = {
      '1': () => page('ab', first: true, next: '2'),
      '2': () => page('cd', next: '3'),
      '3': () => page('ef'),
    };
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: jsonEncode({
            'id': 'songs',
            'name': 'Songs',
            'version': '1.0.0',
            'capabilities': ['readPlaylist', 'resolveStream'],
            'domains': ['api.example.com'],
            'mediaDomains': ['cdn.example.com'],
          }),
          code: '''
            export async function readPlaylist({ pageToken }) {
              const res = await host.http.request({
                url: 'https://api.example.com/' + (pageToken ?? '1'),
              });
              if (res.status !== 200) throw new PluginError('network');
              return JSON.parse(res.body);
            }
            export const resolveStream = ({ trackId }) =>
              ({ url: 'https://cdn.example.com/' + trackId + '.m4a' });
          ''',
        ),
      ],
      log: log,
      httpAdapter: FakeHttp((request) {
        final path = request.uri.pathSegments.last;
        asked.add(path);
        return respond[path]!();
      }),
    );
    container = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => host),
        audioBackendProvider.overrideWithValue(FakeAudioBackend()),
        queueRandomProvider.overrideWithValue(Random(4)),
        playlistPageGapProvider.overrideWithValue(Duration.zero),
      ],
      retry: (_, _) => null,
    );
  });
  tearDown(() async {
    container.dispose();
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  Future<PlaylistPlayFailure?> play({bool shuffle = false}) =>
      container.read(playRemotePlaylistProvider)(p, shuffle: shuffle);
  String inQueue() =>
      container.read(queueProvider).entries.map((e) => e.track.title).join();
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue);
  }

  test('plays the first page and queues every other page in order', () async {
    final third = Completer<FakeResponse>();
    respond['3'] = () => third.future;
    final done = play();
    expect(container.read(startingSourceProvider), p);
    await until(() => inQueue() == 'abcd');
    expect(container.read(playbackProvider)!.track.title, 'a');
    third.complete(page('ef'));
    expect(await done, isNull);
    expect(inQueue(), 'abcdef');
    expect(asked, ['1', '2', '3']);
    expect(container.read(playingSourceProvider), p);
  });

  test('says it started once, when the first songs are in the queue', () async {
    final started = <String>[];
    respond['1'] = () => page('AB', first: true, next: '2');
    await container.read(playRemotePlaylistProvider)(
      p,
      onStarted: () => started.add(inQueue()),
    );
    expect(started, ['cd']);
  });

  test('the page being open or closed makes no difference', () async {
    final second = Completer<FakeResponse>();
    respond['2'] = () => second.future;
    final page1 = container.listen(remotePlaylistProvider(p), (_, _) {});
    await until(
      () => container.read(remotePlaylistProvider(p)).tracks.isNotEmpty,
    );
    final done = play();
    await until(() => asked.length == 2);
    page1.close();
    await Future<void>.delayed(Duration.zero);
    second.complete(page('cd', next: '3'));
    expect(await done, isNull);
    expect(inQueue(), 'abcdef');
    expect(asked, ['1', '2', '3']);
  });

  test('clearing the queue half way stops the reading', () async {
    final second = Completer<FakeResponse>();
    respond['2'] = () => second.future;
    final done = play();
    await until(() => asked.length == 2);
    await container.read(queueProvider.notifier).clear();
    second.complete(page('cd', next: '3'));
    expect(await done, isNull);
    expect(inQueue(), '');
    expect(container.read(playbackProvider), isNull);
    expect(asked, ['1', '2']);
  });

  test('what the user queued meanwhile stays behind the list', () async {
    final second = Completer<FakeResponse>();
    respond['2'] = () => second.future;
    final done = play();
    await until(() => asked.length == 2);
    await container.read(queueProvider.notifier).add([
      const Track(
        ref: TrackRef(pluginId: 'songs', trackId: 'X'),
        title: 'X',
        author: '',
      ),
    ]);
    second.complete(page('cd', next: '3'));
    await done;
    expect(inQueue(), 'abcdefX');
  });

  test('failing half way says how many are in the queue', () async {
    respond['3'] = () => const FakeResponse(503);
    final failure = await play();
    expect(failure!.error, isA<NetworkError>());
    expect(failure.queued, 4);
    expect(inQueue(), 'abcd');
    expect(container.read(playbackProvider)!.track.title, 'a');
  });

  test(
    'failing at once leaves what is playing, and pressing again works',
    () async {
      respond['1'] = () => const FakeResponse(503);
      final keepsOpen = container.listen(remotePlaylistProvider(p), (_, _) {});
      final failure = await play();
      expect(failure!.queued, 0);
      expect(container.read(startingSourceProvider), isNull);
      expect(inQueue(), '');
      respond['1'] = () => page('ab', first: true, next: '2');
      expect(await play(), isNull);
      expect(inQueue(), 'abcdef');
      keepsOpen.close();
    },
  );

  test('pressing play twice reads each page once', () async {
    final first = play();
    final second = play(shuffle: true);
    expect(await first, isNull);
    expect(await second, isNull);
    expect(asked, ['1', '2', '3']);
    final queue = container.read(queueProvider);
    expect(queue.shuffled, isTrue);
    expect(queue.entries.map((e) => e.track.title).toSet(), hasLength(6));
    expect(
      queue.unshuffle().entries.map((e) => e.track.title).join(),
      'abcdef',
    );
  });

  test(
    'songs that need membership stay out of the queue, on every page',
    () async {
      respond = {
        '1': () => page('Ab', first: true, next: '2'),
        '2': () => page('CD', next: '3'),
        '3': () => page('eF'),
      };
      expect(await play(), isNull);
      expect(inQueue(), 'be');
      expect(container.read(playbackProvider)!.track.title, 'b');
      expect(await play(shuffle: true), isNull);
      expect(inQueue().split('').toSet(), {'b', 'e'});
    },
  );

  test(
    'when the first page is all for members it starts from the next',
    () async {
      respond['1'] = () => page('AB', first: true, next: '2');
      expect(await play(), isNull);
      expect(inQueue(), 'cdef');
      expect(container.read(playbackProvider)!.track.title, 'c');
    },
  );

  test(
    'all for members: nothing plays, nothing changes, and it says why',
    () async {
      respond = {'1': () => page('AB', first: true)};
      final failure = await play();
      expect(
        failure!.error,
        isA<Unavailable>().having(
          (e) => e.reason,
          'reason',
          UnavailableReason.membershipRequired,
        ),
      );
      expect(failure.queued, 0);
      expect(inQueue(), '');
      expect(container.read(startingSourceProvider), isNull);
    },
  );

  test('a playlist without songs says so', () async {
    respond = {'1': () => page('', first: true)};
    expect(await play(), (error: null, queued: 0));
    expect(inQueue(), '');
    expect(container.read(startingSourceProvider), isNull);
  });

  test('when some are unavailable for another reason, it does not say '
      'membership would help', () async {
    respond = {
      '1': () => FakeResponse.json({
        'playlist': {'id': 'p', 'title': 'P', 'trackCount': 2},
        'tracks': [
          {'id': 'a', 'title': 'a', 'author': '', 'access': 'membership'},
          {'id': 'b', 'title': 'b', 'author': '', 'access': 'unavailable'},
        ],
      }),
    };
    final failure = await play();
    expect(
      failure!.error,
      isA<Unavailable>().having(
        (e) => e.reason,
        'reason',
        UnavailableReason.other,
      ),
    );
    expect(inQueue(), '');
  });

  test('closing the app half way does nothing more', () async {
    final second = Completer<FakeResponse>();
    respond['2'] = () => second.future;
    final done = play();
    await until(() => asked.length == 2);
    container.dispose();
    second.complete(page('cd', next: '3'));
    expect(await done, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(asked, ['1', '2']);
  });
}
