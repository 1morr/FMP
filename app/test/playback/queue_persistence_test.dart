import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/app/storage_notice.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_audio_backend.dart';
import '../support/fake_http.dart';
import '../support/fjs.dart';

/// 佇列與進度跨重啟保存（brief〈播放〉）：在一個 [ProviderContainer] 裡排佇列、
/// 播放，關掉它與資料庫，再用同一個資料庫檔照 `main` 的做法讀回、開第二個
/// container，像重開 App。插件跑在真的引擎裡，音訊後端換成
/// [FakeAudioBackend]。零聯網。
void main() {
  late Directory dir;
  late Log log;
  late PluginHost host;
  late FakeAudioBackend backend;
  late AppDatabase database;
  late StorageNotice? notice;
  late ProviderContainer container;
  final startedAt = DateTime.utc(2026, 11, 18, 9, 30, 15);

  Track track(String id) => Track(
    ref: TrackRef(pluginId: 'songs', trackId: id),
    title: 'Title $id',
    author: 'Author $id',
    duration: const Duration(minutes: 3),
    coverUrl: 'https://img.example.com/$id.webp',
    coverLargeUrl: 'https://img.example.com/$id-large.webp',
  );

  File databaseFile() => File('${dir.path}/fmp.sqlite');

  /// 照 `main`：開資料庫、讀回上次的佇列（[openStorage]），再開 container。
  Future<void> launch() async {
    final storage = await openStorage(
      databaseFile(),
      log,
      now: () => startedAt,
    );
    database = storage.database!;
    notice = storage.notice;
    final saved = storage.saved;
    backend = FakeAudioBackend();
    container = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => host),
        audioBackendProvider.overrideWithValue(backend),
        queueRandomProvider.overrideWithValue(Random(1)),
        appDatabaseProvider.overrideWithValue(database),
        savedQueueProvider.overrideWithValue(saved),
      ],
      retry: (_, _) => null,
    );
    // App 一開就有畫面讀佇列（迷你播放器的上一首、下一首），控制器跟著建起來。
    container.read(queueProvider);
  }

  /// 等寫入做完，關掉 App 與資料庫，再開一次。
  Future<void> restart() async {
    await container.read(queueSaverProvider)!.idle;
    container.dispose();
    await database.close();
    await launch();
  }

  setUpAll(loadFjsForTests);
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('fmp_persist_');
    log = await Log.open(
      Directory('${dir.path}/logs'),
      minimumLevel: LogLevel.debug,
    );
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: jsonEncode({
            'id': 'songs',
            'name': 'Songs',
            'version': '1.0.0',
            'capabilities': ['search', 'resolveStream'],
            'domains': ['api.example.com'],
          }),
          code: '''
            export async function search() { return { tracks: [] }; }
            export async function resolveStream({ trackId }) {
              return { url: 'https://cdn.example.com/' + trackId + '.m4a' };
            }
          ''',
        ),
      ],
      log: log,
      httpAdapter: FakeHttp((_) => const FakeResponse(404)),
    );
    await launch();
  });
  tearDown(() async {
    await container.read(queueSaverProvider)!.idle;
    container.dispose();
    await database.close();
    await host.close();
    await log.close();
    dir.deleteSync(recursive: true);
  });

  QueueController queue() => container.read(queueProvider.notifier);
  Queue current() => container.read(queueProvider);
  PlaybackState? playback() => container.read(playbackProvider);
  List<String> ids(Queue queue) => [
    for (final e in queue.entries) e.track.ref.trackId,
  ];
  List<String> loaded() => [
    for (final stream in backend.loaded) stream.url.pathSegments.last,
  ];

  /// 等插件解析、後端開始播（真的引擎要真的時間）。
  Future<void> settle() async {
    for (var i = 0; i < 50; i++) {
      final status = playback()?.status;
      if (status != PlaybackStatus.resolving &&
          status != PlaybackStatus.loading) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// 後端回報播到 [position]。
  void playedTo(Duration position) =>
      backend.emit(backend.state.copyWith(position: position));

  test('a queue an older version saved without a current track opens stopped '
      'at its last track, at 0, and does not play by itself', () async {
    await queue().add([track('a'), track('b')]);
    await container.read(queueSaverProvider)!.idle;
    await database.customStatement(
      'UPDATE queue_states SET current_entry_id = NULL, position_ms = 5000',
    );
    await restart();

    expect(ids(current()), ['a', 'b']);
    expect(current().currentIndex, 1);
    expect(playback()!.track, track('b'));
    expect(playback()!.status, PlaybackStatus.paused);
    expect(playback()!.position, Duration.zero);
    expect(loaded(), isEmpty);
  });

  test('stopping at the track before a removed last one survives a '
      'restart', () async {
    await queue().add([track('a'), track('b')]);
    await queue().next();
    await queue().remove(1);
    await restart();
    expect(current().current!.track, track('a'));
    expect(playback()!.status, PlaybackStatus.paused);
    expect(playback()!.position, Duration.zero);
    expect(loaded(), isEmpty);
  });

  test('the queue and its current track come back after a restart, paused '
      'where it was, without playing', () async {
    await queue().add([track('a'), track('b'), track('c')]);
    await queue().next();
    await settle();
    playedTo(const Duration(minutes: 1, seconds: 23));

    await restart();

    expect(ids(current()), ['a', 'b', 'c']);
    expect(current().current?.track, track('b'));
    expect(playback()?.track, track('b'));
    expect(playback()?.status, PlaybackStatus.paused);
    expect(playback()?.position, const Duration(minutes: 1, seconds: 23));
    expect(backend.calls, isEmpty);
  });

  test(
    'play after a restart resolves the track and starts where it was',
    () async {
      await queue().add([track('a'), track('b')]);
      await settle();
      playedTo(const Duration(seconds: 42));

      await restart();
      await container.read(playbackProvider.notifier).playPause();
      await settle();

      expect(loaded(), ['a.m4a']);
      expect(backend.calls, ['load', 'seek 42000', 'play']);
      expect(playback()?.status, PlaybackStatus.playing);
    },
  );

  test(
    'seeking a restored track before playing moves where it will start',
    () async {
      await queue().add([track('a')]);
      await settle();
      playedTo(const Duration(seconds: 42));

      await restart();
      await container
          .read(playbackProvider.notifier)
          .seek(const Duration(minutes: 2));

      expect(playback()?.position, const Duration(minutes: 2));
      expect(backend.calls, isEmpty);
      await container.read(playbackProvider.notifier).playPause();
      await settle();
      expect(backend.calls, ['load', 'seek 120000', 'play']);
    },
  );

  test("a track's large cover comes back after a restart", () async {
    await queue().add([track('a')]);
    await settle();

    await restart();

    expect(
      current().current?.track.coverLargeUrl,
      'https://img.example.com/a-large.webp',
    );
  });

  test('seeking saves the new position right away', () async {
    await queue().add([track('a')]);
    await settle();
    playedTo(const Duration(seconds: 10));
    await container
        .read(playbackProvider.notifier)
        .seek(const Duration(seconds: 13));

    await restart();

    expect(playback()?.position, const Duration(seconds: 13));
  });

  test('during temporary play, the temporary track and its position come '
      'back after a restart, with the same tracks coming next', () async {
    await queue().add([track('a'), track('b'), track('c')]);
    await settle();
    playedTo(const Duration(minutes: 1, seconds: 42));
    await queue().playTemporarily(track('x'));
    await settle();
    playedTo(const Duration(minutes: 2));

    await restart();

    expect(ids(current()), ['a', 'b', 'c']);
    expect(current().current?.track, track('a'));
    expect(container.read(temporaryPlayProvider)!.track, track('x'));
    expect(playback()?.track, track('x'));
    expect(playback()?.status, PlaybackStatus.paused);
    expect(playback()?.position, const Duration(minutes: 2));
    expect(backend.calls, isEmpty);

    await container.read(playbackProvider.notifier).playPause();
    await settle();
    expect(loaded(), ['x.m4a']);
    expect(backend.calls, containsAllInOrder(['seek 120000', 'play']));

    backend.calls.clear();
    await queue().next();
    await settle();
    expect(playback()?.track, track('a'));
    expect(backend.calls.where((c) => c.startsWith('seek')), isEmpty);
    await restart();
    expect(container.read(temporaryPlayProvider), isNull);
    expect(playback()?.track, track('a'));
  });

  test('a group of parts comes back at the same part and position, and goes on '
      'through the group before the queue', () async {
    await queue().add([track('a')]);
    await settle();
    await queue().playGroupTemporarily([track('p1'), track('p2'), track('p3')]);
    await settle();
    await queue().next();
    await settle();
    playedTo(const Duration(seconds: 70));

    await restart();

    expect(playback()?.track, track('p2'));
    expect(playback()?.position, const Duration(seconds: 70));
    await container.read(playbackProvider.notifier).playPause();
    await settle();
    for (final id in ['p3', 'a']) {
      backend.emit(
        backend.state.copyWith(
          status: AudioBackendStatus.completed,
          playing: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await settle();
      expect(playback()?.track, track(id));
    }
  });

  test('with an empty queue, the temporary track is still there', () async {
    await queue().playTemporarily(track('x'));
    await settle();
    playedTo(const Duration(seconds: 30));

    await restart();

    expect(current().isEmpty, isTrue);
    expect(playback()?.track, track('x'));
    expect(playback()?.status, PlaybackStatus.paused);
    expect(playback()?.position, const Duration(seconds: 30));
  });

  test('a restart keeps stopping at the track before a removed last '
      'one', () async {
    await queue().add([track('a'), track('b')]);
    await queue().next();
    await queue().playTemporarily(track('x'));
    await settle();
    await queue().remove(1);
    await restart();
    await queue().next();
    expect(playback()?.track, track('a'));
    expect(playback()?.status, PlaybackStatus.paused);
    expect(loaded(), isEmpty);
  });

  test('shuffle turned off after a restart still continues from the track '
      'a queued one was put in front of', () async {
    await queue().add([for (var i = 1; i <= 8; i++) track('$i')]);
    await queue().playAt(4);
    queue().toggleShuffle();
    await queue().playTemporarily(track('x'));
    await settle();
    await queue().playNext([track('n')]);

    await restart();
    queue().toggleShuffle();

    expect(ids(current()), ['1', '2', '3', '4', 'n', '5', '6', '7', '8']);
    expect(current().current?.track, track('n'));
  });

  test('a save of the previous version with temporary data this one cannot '
      'read keeps the queue, position and settings', () async {
    await queue().add([track('a'), track('b')]);
    await settle();
    playedTo(const Duration(seconds: 42));
    await container.read(queueSaverProvider)!.idle;
    await SettingsStore(database).write('appearance.theme', 'dark');

    for (final (index, raw) in [
      'not json',
      '{"index":0,"tracks":[]}',
      '{"index":3,"tracks":[{"pluginId":"songs"}]}',
      '[1,2]',
    ].indexed) {
      await SettingsStore(database).write('playback.temporaryPlay', raw);
      await SettingsStore(database)
          .write('playback.temporaryPlayPositionMs', '999');

      await restart();

      expect(notice, isNull, reason: '$index');
      expect(ids(current()), ['a', 'b'], reason: '$index');
      expect(container.read(temporaryPlayProvider), isNull, reason: '$index');
      expect(playback()?.track, track('a'), reason: '$index');
      expect(playback()?.position, const Duration(seconds: 42));
      final stored = await SettingsStore(database).load();
      expect(stored['appearance.theme'], 'dark');
      expect(stored.keys, isNot(contains('playback.temporaryPlay')));
    }
  });

  test('starting a restored track from its position never saves the start '
      'of the track on the way', () async {
    await queue().add([track('a')]);
    await settle();
    playedTo(const Duration(seconds: 42));
    await restart();
    // 載入完、還沒跳到 0:42 就失敗了。
    backend.failNextSeek = const AudioBackendError(NetworkError(), 'drop');
    await container.read(playbackProvider.notifier).playPause();
    await settle();

    await restart();

    expect(playback()?.position, const Duration(seconds: 42));
  });

  test(
    'after a save fails, the next save writes the whole queue again',
    () async {
      await queue().add([track('a'), track('b')]);
      await settle();
      await container.read(queueSaverProvider)!.idle;
      // 下一次寫佇列的位置失敗（整筆交易回滾）。
      await database.customStatement(
        'CREATE TEMP TRIGGER fail_once BEFORE INSERT ON queue_entries '
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      await queue().add([track('c')]);
      await container.read(queueSaverProvider)!.idle;
      await database.customStatement('DROP TRIGGER fail_once');

      // 只換目前那首；位置的順序和失敗那次一樣。
      await queue().playAt(2);
      await settle();
      await restart();

      expect(notice, isNull);
      expect(ids(current()), ['a', 'b', 'c']);
      expect(current().current?.track, track('c'));
    },
  );

  test('when the first play after a restart fails, playing again still '
      'starts from the saved position, which stays saved', () async {
    await queue().add([track('a')]);
    await settle();
    playedTo(const Duration(seconds: 42));
    await restart();

    // 沒有網路：載入失敗，重新解析一次也一樣。
    backend.failLoadOf = (_) =>
        const AudioBackendError(NetworkError(), 'offline');
    await container.read(playbackProvider.notifier).playPause();
    await settle();
    expect(playback()?.status, PlaybackStatus.failed);

    // 再按一次（播放鈕；Toast 的重試也是 play 同一首）：從 0:42 開始。
    backend.failLoadOf = null;
    await container.read(playbackProvider.notifier).playPause();
    await settle();
    expect(backend.calls, ['load', 'load', 'load', 'seek 42000', 'play']);

    // 開始播之後才換成真的位置；一首別的歌播起來之前，失敗不會把它蓋成 0。
    backend.failLoadOf = (_) =>
        const AudioBackendError(NetworkError(), 'offline');
    await container.read(playbackProvider.notifier).play(track('a'));
    await settle();
    await restart();
    expect(playback()?.position, const Duration(seconds: 42));
  });

  test('shuffle, repeat and both orders come back after a restart', () async {
    await queue().add([for (final id in 'abcdef'.split('')) track(id)]);
    await settle();
    queue().toggleShuffle();
    queue().cycleRepeat();
    // 隨機時「下一首播放」與拖動過的，關掉隨機後不回原位。
    await queue().playNext([track('x')]);
    queue().move(5, 2);
    final before = current();

    await restart();

    final after = current();
    expect(ids(after), ids(before));
    expect(after.current?.id, before.current?.id);
    expect(after.shuffled, isTrue);
    expect(after.repeat, Repeat.all);
    // 原順序也留著：關掉隨機後和沒重啟的一樣。
    expect(ids(after.unshuffle()), ids(before.unshuffle()));
    // 之後加入的位置不和還原的撞號。
    queue().toggleShuffle();
    await queue().add([track('y')]);
    final entryIds = [for (final e in current().entries) e.id];
    expect(entryIds.toSet(), hasLength(entryIds.length));
  });

  test(
    'while playing, the position is saved once it moved 5 seconds',
    () async {
      await queue().add([track('a')]);
      await settle();
      // 後端照著播放一秒一秒回報。
      for (var second = 1; second <= 9; second++) {
        playedTo(Duration(seconds: second));
      }

      await restart();

      expect(playback()?.position, const Duration(seconds: 5));
    },
  );

  test('pausing saves the position right away', () async {
    await queue().add([track('a')]);
    await settle();
    playedTo(const Duration(seconds: 3));
    await container.read(playbackProvider.notifier).pause();

    await restart();

    expect(playback()?.position, const Duration(seconds: 3));
  });

  test('a cleared queue comes back empty, with nothing to play', () async {
    await queue().add([track('a'), track('b')]);
    await settle();
    await queue().clear();

    await restart();

    expect(current().isEmpty, isTrue);
    expect(playback(), isNull);
  });

  test('a queue that has played to its end comes back at the start of its '
      'last track', () async {
    await queue().add([track('a')]);
    await settle();
    playedTo(const Duration(minutes: 3));
    backend.emit(
      backend.state.copyWith(
        status: AudioBackendStatus.completed,
        playing: false,
      ),
    );

    await restart();

    expect(playback()?.track, track('a'));
    expect(playback()?.position, Duration.zero);
  });

  test('saved data that cannot be read back is kept in a copy, the queue '
      'starts empty with a notice, and later saves leave the copy '
      'alone', () async {
    await queue().add([track('a'), track('b')]);
    await settle();
    await container.read(queueSaverProvider)!.idle;
    // 目前那首指向一個不存在的位置。
    await database.customStatement('DELETE FROM queue_entries');
    await database.customStatement(
      "INSERT INTO queue_entries VALUES (7, 0, NULL, 'songs', 'kept', "
      "'Kept', 'K', NULL, NULL, NULL)",
    );

    await restart();

    expect(notice, StorageNotice.queueUnreadable);
    expect(current().isEmpty, isTrue);
    expect(playback(), isNull);
    final backup = File('${databaseFile().path}.unreadable-20261118T093015Z');
    expect(backup.existsSync(), isTrue);
    final bytes = backup.readAsBytesSync();
    // 另存的那份有讀不回來時的資料。
    final copy = AppDatabase.open(backup);
    expect((await copy.select(copy.queueEntries).get()).single.trackId, 'kept');
    expect(await copy.select(copy.queueStates).get(), hasLength(1));
    await copy.close();

    // 之後照常保存，只寫原本的檔；下次開就讀回新的佇列、沒有提示。
    await queue().add([track('c')]);
    await settle();
    await restart();

    expect(notice, isNull);
    expect(ids(current()), ['c']);
    expect(backup.readAsBytesSync(), bytes);
  });
}
