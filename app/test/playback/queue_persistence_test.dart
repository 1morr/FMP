import 'dart:async';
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
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_audio_backend.dart';
import '../support/fake_http.dart';
import '../support/fake_network.dart';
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
  late FakeNetwork network;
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
    playCount: 1234,
    partCount: 2,
    url: 'https://example.com/$id',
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
    network = FakeNetwork();
    container = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => host),
        networkCheckProvider.overrideWithValue(network),
        audioBackendProvider.overrideWithValue(backend),
        queueRandomProvider.overrideWithValue(Random(1)),
        appDatabaseProvider.overrideWithValue(database),
        savedQueueProvider.overrideWithValue(saved),
        savedSettingsProvider.overrideWithValue(storage.settings),
        savedPlayHistoryProvider.overrideWithValue(storage.recent),
      ],
      retry: (_, _) => null,
    );
    // App 一開就有畫面讀佇列（迷你播放器的上一首、下一首），控制器跟著建起來。
    container.read(queueProvider);
  }

  /// 等寫入做完，關掉 App 與資料庫，再開一次。
  Future<void> restart() async {
    await container.read(queueSaverProvider)!.idle;
    await container.read(playHistoryProvider.notifier).idle;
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
            'mediaDomains': ['cdn.example.com'],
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
    await container.read(playHistoryProvider.notifier).idle;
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

  test('after a restart the ✓ still takes out the one the ＋ added, not the '
      "queue's own copy", () async {
    await queue().add([track('a'), track('b')]);
    await queue().playTemporarily(track('b'));
    await settle();
    await queue().remove(1);
    await queue().toggleKept(track('b'));
    expect(ids(current()), ['a', 'b']);
    await restart();

    final b = track('b');
    expect(container.read(keepingProvider(b.ref)).kept, isTrue);
    await queue().toggleKept(b);
    expect(ids(current()), ['a']);
    await queue().add([b]);
    await restart();

    expect(container.read(keepingProvider(b.ref)), (queued: true, kept: false));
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
      // 下一次存檔清掉。
      queue().cycleRepeat();
      await container.read(queueSaverProvider)!.idle;
      final stored = await SettingsStore(database).load();
      expect(stored['appearance.theme'], 'dark');
      expect(stored.keys, isNot(contains('playback.temporaryPlay')));
    }
  });

  // 選填欄位壞掉只當成不知道，不能讓整組臨時播放、整個佇列或整段紀錄跟著丟。
  // 每一個是（欄位、JSON 裡的值、SQL 的值）。
  const badOptional = [
    ('playCount', '"many"', "'many'"),
    ('playCount', '-5', '-5'),
    ('playCount', '1.5', '1.5'),
    ('partCount', '"two"', "'two'"),
    ('partCount', '-1', '-1'),
    ('partCount', '0', '0'),
    ('url', '12', "x'00ff'"),
    ('url', '""', "''"),
  ];
  Track without(Track t, String field) => Track(
    ref: t.ref,
    title: t.title,
    author: t.author,
    duration: t.duration,
    coverUrl: t.coverUrl,
    coverLargeUrl: t.coverLargeUrl,
    playCount: field == 'playCount' ? null : t.playCount,
    partCount: field == 'partCount' ? null : t.partCount,
    url: field == 'url' ? null : t.url,
  );
  String column(String field) => switch (field) {
    'playCount' => 'play_count',
    'partCount' => 'part_count',
    _ => field,
  };

  for (final (field, json, sql) in badOptional) {
    test('a saved temporary play whose $field is $json keeps the group and the '
        'position; only that is unknown', () async {
      await queue().add([track('a')]);
      await queue().playGroupTemporarily([track('p1'), track('p2')], start: 1);
      await settle();
      playedTo(const Duration(seconds: 70));
      await container.read(queueSaverProvider)!.idle;
      final settings = SettingsStore(database);
      const key = 'playback.temporaryPlay';
      final saved =
          jsonDecode((await settings.load())[key]!) as Map<String, Object?>;
      ((saved['tracks']! as List)[1] as Map)[field] = jsonDecode(json);
      await settings.write(key, jsonEncode(saved));

      await restart();
      final temporary = container.read(temporaryPlayProvider);
      expect(temporary?.group, [track('p1'), without(track('p2'), field)]);
      expect(temporary?.index, 1);
      expect(playback()?.position, const Duration(seconds: 70));

      // 之後的寫入也不會把它清掉。
      queue().cycleRepeat();
      await restart();
      expect(container.read(temporaryPlayProvider)?.group, hasLength(2));
    });

    test('a saved queue track whose $field is $sql keeps the queue', () async {
      await queue().add([track('a'), track('b')]);
      await settle();
      playedTo(const Duration(seconds: 42));
      await container.read(queueSaverProvider)!.idle;
      await database.customStatement(
        "UPDATE queue_entries SET ${column(field)} = $sql WHERE track_id = 'b'",
      );

      await restart();
      expect(notice, isNull);
      expect(
        [for (final e in current().entries) e.track],
        [track('a'), without(track('b'), field)],
      );
      expect(playback()?.position, const Duration(seconds: 42));
    });
  }

  test('the song played temporarily, then played from the queue but closed '
      'before it sounds, comes back at its start (ISSUES 63)', () async {
    await queue().add([track('a')]);
    await queue().playTemporarily(track('a'));
    await settle();
    playedTo(const Duration(seconds: 42));
    await restart();
    expect(playback()?.position, const Duration(seconds: 42));

    backend.holdLoad = Completer(); // 一直沒出聲。
    unawaited(queue().playAt(0));
    await restart();
    expect(container.read(temporaryPlayProvider), isNull);
    expect(playback()?.position, Duration.zero);
  });

  for (final (name, press) in [
    (
      'added again after clearing the queue',
      () async {
        await queue().clear();
        await queue().add([track('a')]);
      },
    ),
    ('at another place in the queue', () => queue().playAt(1)),
  ]) {
    test('the restored song $name starts over (ISSUES 61)', () async {
      await queue().add([track('a'), track('a')]);
      await settle();
      playedTo(const Duration(seconds: 42));
      await restart();
      expect(playback()?.position, const Duration(seconds: 42));

      await press();
      await settle();
      expect(playback()?.status, PlaybackStatus.playing);
      expect(backend.calls, ['load', 'play']);
    });
  }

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
      await container.read(queueSaverProvider)!.idle;
      // 後端照著播放一秒一秒回報。
      for (var second = 1; second <= 9; second++) {
        playedTo(Duration(seconds: second));
        // 真的播放隔一秒才回報一次，前一筆早寫完了。
        await container.read(queueSaverProvider)!.idle;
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
      "'Kept', 'K', NULL, NULL, NULL, NULL, NULL, NULL)",
    );

    await restart();

    expect(notice, isA<QueueUnreadable>());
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

  // 資料檢查（票 074）：寫入失敗、清理失敗、被硬關之後重開。

  Future<void> idle() => container.read(queueSaverProvider)!.idle;

  /// 讓寫 [table] 的 [operation] 失敗（整筆交易回滾）；[when] 是 SQL 條件。
  Future<void> failWrites(
    String name,
    String operation,
    String table, {
    String? when,
    bool temporary = true,
  }) => database.customStatement(
    'CREATE ${temporary ? 'TEMP ' : ''}TRIGGER $name BEFORE $operation ON '
    "$table ${when == null ? '' : 'WHEN $when '}"
    "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
  );

  Future<void> heal(String name) =>
      database.customStatement('DROP TRIGGER $name');

  Future<Map<String, String>> stored() => SettingsStore(database).load();

  TemporaryPlay? temporary() => container.read(temporaryPlayProvider);

  test('failing to clear unreadable temporary data leaves the queue '
      'alone', () async {
    await queue().add([track('a'), track('b')]);
    await settle();
    playedTo(const Duration(seconds: 42));
    await idle();
    await SettingsStore(database).write('playback.temporaryPlay', '{"bad');
    await failWrites(
      'keep_keys',
      'DELETE',
      'setting_entries',
      temporary: false,
    );

    await restart();

    expect(notice, isNull);
    expect(ids(current()), ['a', 'b']);
    expect(playback()?.position, const Duration(seconds: 42));
    // 之後的寫入清不掉也照樣只是沒寫進去。
    playedTo(const Duration(seconds: 50));
    await restart();
    expect(ids(current()), ['a', 'b']);
  });

  test('a failed queue write followed at once by another never leaves a '
      'queue that does not add up', () async {
    await queue().add([track('a'), track('b'), track('c')]);
    await settle();
    await idle();
    await failWrites('no_entries', 'INSERT', 'queue_entries');

    unawaited(queue().add([track('d')]));
    unawaited(queue().playAt(3));
    await settle();
    await restart();

    expect(notice, isNull);
    expect(ids(current()), ['a', 'b', 'c']);
    expect(current().current?.track, track('a'));
  });

  test('after a failed write, the next progress update writes what is '
      'missing, without another action', () async {
    await queue().add([track('a'), track('b')]);
    await settle();
    await idle();
    await failWrites('no_entries', 'INSERT', 'queue_entries');
    await queue().add([track('c')]);
    await idle();
    await heal('no_entries');

    // 不到平常會寫的 5 秒。
    playedTo(const Duration(seconds: 1));
    await restart();

    expect(ids(current()), ['a', 'b', 'c']);
    expect(playback()?.position, const Duration(seconds: 1));
  });

  test('when writing the next part fails, its progress is not written onto '
      'the previous part', () async {
    await queue().playGroupTemporarily([track('p1'), track('p2')]);
    await settle();
    playedTo(const Duration(seconds: 70));
    await idle();
    await failWrites(
      'no_temporary',
      'INSERT',
      'setting_entries',
      when: "NEW.key = 'playback.temporaryPlay'",
    );

    await queue().next();
    await settle();
    playedTo(const Duration(seconds: 10));
    await restart();

    expect(playback()?.track, track('p1'));
    expect(playback()?.position, const Duration(seconds: 70));
  });

  test('choosing a queue track during temporary play is one write: cut off '
      'after the first, nothing is half done', () async {
    await queue().add([track('a'), track('b'), track('c')]);
    await settle();
    await queue().playTemporarily(track('x'));
    await settle();
    playedTo(const Duration(seconds: 120));
    await idle();
    // 第一筆交易之後的全部寫不進去，像在兩筆之間被強制結束。
    await database.customStatement('CREATE TEMP TABLE written (n)');
    await database.customStatement(
      'CREATE TEMP TRIGGER count_writes AFTER UPDATE ON queue_states '
      'BEGIN INSERT INTO written VALUES (1); END',
    );
    await failWrites(
      'killed',
      'INSERT',
      'queue_states',
      when: 'EXISTS (SELECT 1 FROM written)',
    );

    await queue().playAt(2);
    await settle();
    await restart();

    expect(temporary(), isNull);
    expect(current().current?.track, track('c'));
  });

  group('the temporary track is the queue track to go back to', () {
    Future<void> detour() async {
      await queue().add([track('a'), track('b')]);
      await settle();
      playedTo(const Duration(seconds: 102));
      await queue().playTemporarily(track('a'));
      await settle();
      playedTo(const Duration(seconds: 120));
    }

    for (final (how, back) in <(String, Future<void> Function())>[
      ('next', () => queue().next()),
      ('previous', () => queue().previous()),
      ('choosing it', () => queue().playAt(0)),
    ]) {
      test('after a restart, $how plays it from the beginning', () async {
        await detour();
        await restart();
        expect(temporary(), isNotNull);
        expect(playback()?.position, const Duration(seconds: 120));

        await back();
        await settle();

        expect(backend.calls.where((c) => c.startsWith('seek')), isEmpty);
        expect(backend.calls, contains('play'));
      });
    }

    test('quitting while it is still resolving saves the beginning', () async {
      await detour();
      final hold = backend.holdLoad = Completer<void>();
      unawaited(queue().next());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // 還卡著就關掉。
      await restart();
      hold.complete();

      expect(temporary(), isNull);
      expect(playback()?.position, Duration.zero);
    });

    test(
      'starting it temporarily does not inherit the queue position',
      () async {
        await queue().add([track('a')]);
        await settle();
        playedTo(const Duration(seconds: 102));
        final hold = backend.holdLoad = Completer<void>();
        unawaited(queue().playTemporarily(track('a')));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        // 還卡著就關掉。
        await restart();
        hold.complete();

        expect(temporary(), isNotNull);
        expect(playback()?.position, Duration.zero);
      },
    );
  });

  for (final bad in ['-1', '9223372036854775807', '99999999999999999999']) {
    test('a temporary position of $bad is unreadable', () async {
      await queue().add([track('a')]);
      await queue().playTemporarily(track('x'));
      await settle();
      await idle();
      await SettingsStore(database)
          .write('playback.temporaryPlayPositionMs', bad);

      await restart();

      expect(temporary(), isNull);
      expect(ids(current()), ['a']);
      expect(playback()?.position, Duration.zero);
    });
  }

  for (final bad in [-5, 9223372036854775807]) {
    test('a queue position of $bad opens the queue at the start', () async {
      await queue().add([track('a')]);
      await settle();
      await idle();
      await database.customStatement(
        'UPDATE queue_states SET position_ms = $bad',
      );

      await restart();

      expect(notice, isNull);
      expect(ids(current()), ['a']);
      expect(playback()?.position, Duration.zero);
    });
  }

  test('left-over keys are ignored and cleared by the next save', () async {
    await queue().add([track('a'), track('b')]);
    await settle();
    await idle();
    final store = SettingsStore(database);
    await store.write('playback.temporaryPlayPositionMs', '5000');
    await store.write('playback.queueResumeBefore', '77');

    await restart();
    expect(temporary(), isNull);
    expect(ids(current()), ['a', 'b']);

    await queue().add([track('c')]);
    await idle();
    expect((await stored()).keys, isNot(anyElement(startsWith('playback.'))));
  });

  test('a failed write is logged without what was being written', () async {
    await failWrites('no_entries', 'INSERT', 'queue_entries');
    await queue().add([track('secret')]);
    await settle();
    await idle();
    await log.close();
    final text = File('${dir.path}/logs/${Log.fileName}').readAsStringSync();
    log = await Log.open(
      Directory('${dir.path}/logs'),
      minimumLevel: LogLevel.debug,
    );

    expect(text, contains('Saving the queue failed'));
    expect(text, contains('SQLite code'));
    for (final part in ['Title secret', 'Author secret', 'img.example.com']) {
      expect(text, isNot(contains(part)));
    }
  });

  // 檢查者試過是好的，留成測試。
  test('a progress update of a long queue does not rewrite its '
      'entries', () async {
    await queue().add([for (var i = 0; i < 1200; i++) track('$i')]);
    await settle();
    await idle();
    await failWrites('entries_inserted', 'INSERT', 'queue_entries');
    await failWrites('entries_deleted', 'DELETE', 'queue_entries');

    playedTo(const Duration(seconds: 30));
    await restart();

    expect(current().entries, hasLength(1200));
    expect(playback()?.position, const Duration(seconds: 30));
  });

  test('a write cut off part way leaves the previous state whole', () async {
    await queue().add([track('a'), track('b')]);
    await settle();
    playedTo(const Duration(seconds: 42));
    await idle();
    await failWrites('late', 'INSERT', 'setting_entries');

    // 佇列的位置先寫好，臨時播放那幾筆才失敗。
    unawaited(queue().add([track('c')]));
    unawaited(queue().playTemporarily(track('x')));
    await settle();
    await restart();

    expect(ids(current()), ['a', 'b']);
    expect(temporary(), isNull);
    expect(playback()?.position, const Duration(seconds: 42));
  });

  // 播放紀錄（決定 0136）。

  List<String> recent() => [
    for (final t in container.read(playHistoryProvider)) t.ref.trackId,
  ];

  /// 資料庫裡的每一筆，舊到新。
  Future<List<String>> plays() async {
    await container.read(playHistoryProvider.notifier).idle;
    return [
      for (final row
          in await database.select(database.playHistoryEntries).get())
        row.trackId,
    ];
  }

  Playback player() => container.read(playbackProvider.notifier);

  test('what was heard comes back after a restart, the latest first and each '
      'track once', () async {
    for (final id in ['a', 'b', 'c', 'a']) {
      await queue().playTemporarily(track(id));
      await settle();
    }
    expect(recent(), ['a', 'c', 'b']);

    await restart();
    expect(recent(), ['a', 'c', 'b']);
    expect(container.read(playHistoryProvider).first, track('a'));
    expect(await plays(), ['a', 'b', 'c', 'a']);
  });

  test('pausing, seeking, buffering and reopening stay one play', () async {
    await queue().add([track('a')]);
    await settle();
    await player().pause();
    await player().resume();
    await player().seek(const Duration(seconds: 30));
    backend.emit(backend.state.copyWith(status: AudioBackendStatus.buffering));
    backend.emit(backend.state.copyWith(status: AudioBackendStatus.ready));
    // 壞了從原本的位置重開。
    backend.emit(
      backend.state.copyWith(
        status: AudioBackendStatus.failed,
        error: () => const AudioBackendError(ParseFailure(), 'broken'),
      ),
    );
    await pumpEventQueue();
    await settle();
    expect(loaded(), hasLength(2));
    expect(playback()?.status, PlaybackStatus.playing);
    expect(await plays(), ['a']);

    // 出過聲之後失敗，再按播放也還是同一次。
    backend.failLoadOf = (_) =>
        const AudioBackendError(ParseFailure(), 'broken');
    backend.emit(
      backend.state.copyWith(
        status: AudioBackendStatus.failed,
        error: () => const AudioBackendError(ParseFailure(), 'broken'),
      ),
    );
    await pumpEventQueue();
    await settle();
    expect(playback()?.status, PlaybackStatus.failed);
    final failed = playback()!;
    backend.failLoadOf = null;
    await player().resume();
    await settle();
    expect(playback()?.status, PlaybackStatus.playing);
    expect(await plays(), ['a']);

    // 換過歌之後才按那個提示的「重試」：重新播它。
    await queue().playTemporarily(track('b'));
    await settle();
    await player().retry(failed);
    await settle();
    expect(await plays(), ['a', 'b', 'a']);
  });

  test('retrying from the notice after it had sounded is the same play, from '
      'where it stopped', () async {
    await queue().add([track('a')]);
    await settle();
    playedTo(const Duration(seconds: 30));
    backend.failLoadOf = (_) =>
        const AudioBackendError(ParseFailure(), 'broken');
    backend.emit(
      backend.state.copyWith(
        status: AudioBackendStatus.failed,
        error: () => const AudioBackendError(ParseFailure(), 'broken'),
      ),
    );
    await pumpEventQueue();
    await settle();
    backend.failLoadOf = null;
    backend.calls.clear();

    // 提示拿到的是這一份。
    await player().retry(container.read(playbackFailureProvider)!.state);
    await settle();
    expect(playback()?.status, PlaybackStatus.playing);
    expect(backend.calls, contains('seek 30000'));
    expect(await plays(), ['a']);
  });

  test('repeating one track is one play every round, and so is playing it '
      'again after the end', () async {
    await queue().add([track('a')]);
    await settle();
    queue()
      ..cycleRepeat()
      ..cycleRepeat();
    expect(current().repeat, Repeat.one);
    for (var i = 0; i < 2; i++) {
      backend.advance();
      await pumpEventQueue();
      await settle();
    }
    expect(await plays(), ['a', 'a', 'a']);
    expect(recent(), ['a']);

    queue().cycleRepeat();
    await pumpEventQueue();
    backend.emit(backend.state.copyWith(status: AudioBackendStatus.completed));
    await pumpEventQueue();
    expect(playback()?.status, PlaybackStatus.completed);
    await player().resume();
    await settle();
    expect(await plays(), hasLength(4));
  });

  test('a track that fails before it sounds, or is paused before, was not '
      'heard', () async {
    backend.failLoadOf = (_) =>
        const AudioBackendError(ParseFailure(), 'broken');
    await queue().playTemporarily(track('a'));
    await settle();
    expect(playback()?.status, PlaybackStatus.failed);

    backend.failLoadOf = null;
    final playing = queue().playTemporarily(track('b'));
    await player().pause();
    await playing;
    await settle();
    expect(playback()?.status, PlaybackStatus.paused);
    expect(await plays(), isEmpty);
    expect(recent(), isEmpty);
  });

  test('opening the app is not a play; going on from there is, with '
      'everything known about the track', () async {
    await queue().add([track('a')]);
    await settle();
    await restart();
    expect(await plays(), ['a']);

    await player().resume();
    await settle();
    expect(await plays(), ['a', 'a']);
    // 佇列也留著網址、播放數與分 P 數。
    expect(container.read(playHistoryProvider).single, track('a'));
    expect((await PlayHistoryStore(database).recent(1)).single, track('a'));
  });

  test('every part is a track of its own', () async {
    await queue().playGroupTemporarily([track('v'), track('v?p=2')]);
    await settle();
    await queue().next();
    await settle();
    expect(recent(), ['v?p=2', 'v']);
  });

  test('a history that cannot be written does not stop the music, and the '
      'log says nothing about the track', () async {
    await failWrites('full', 'INSERT', 'play_history_entries');
    await queue().playTemporarily(track('secret'));
    await settle();
    expect(playback()?.status, PlaybackStatus.playing);
    expect(recent(), ['secret']);
    expect(await plays(), isEmpty);
    await heal('full');

    final line = File('${dir.path}/logs/${Log.fileName}')
        .readAsStringSync()
        .split('\n')
        .singleWhere((l) => l.contains('Saving the play history failed'));
    expect(line, isNot(contains('secret')));
  });

  test('clearing forgets everything', () async {
    await queue().playTemporarily(track('a'));
    await settle();
    await container.read(playHistoryProvider.notifier).clear();
    expect(recent(), isEmpty);
    expect(await plays(), isEmpty);
  });
}
