import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/queue_saver.dart';

/// [QueueSaver] 配真的暫存 SQLite：隨機的佇列操作夾雜隨機的寫入失敗與重開。
/// 重開讀回的一定是上次確認寫好之後出現過的某一個完整狀態。
void main() {
  /// 讓寫入失敗的位置：交易裡早、中、晚各處。
  const writes = [
    ('DELETE', 'queue_entries'),
    ('INSERT', 'queue_entries'),
    ('INSERT', 'queue_states'),
    ('INSERT', 'setting_entries'),
    ('DELETE', 'setting_entries'),
  ];

  Track track(int n) => Track(
    ref: TrackRef(pluginId: 'p', trackId: 't$n'),
    title: 'T$n',
    author: 'A',
  );

  /// 重開後看得出差別的全部內容。
  String describe(Queue queue, TemporaryPlay? temporary, Duration position) => [
    [for (final e in queue.entries) '${e.id}:${e.track.title}'],
    queue.current?.id,
    queue.nextEntryId,
    queue.shuffled,
    queue.repeat,
    queue.originalOrder,
    queue.resumeBefore,
    if (temporary != null)
      (
        [for (final t in temporary.group) t.title],
        temporary.index,
        temporary.stopEntryId,
      ),
    temporary == null && queue.current == null ? Duration.zero : position,
  ].join(' | ');

  test('random operations, failing writes and restarts', () async {
    final dir = Directory.systemTemp.createTempSync('fmp_saver_');
    final log = await Log.open(
      Directory('${dir.path}/logs'),
      minimumLevel: LogLevel.error,
    );
    addTearDown(() async {
      await log.close();
      dir.deleteSync(recursive: true);
    });

    var failures = 0;
    var restarts = 0;
    for (var seed = 0; seed < 150; seed++) {
      final random = Random(seed);
      final file = File('${dir.path}/$seed.sqlite');
      var database = AppDatabase.open(file);
      var saver = QueueSaver(QueueStore(database), log, null);
      var queue = Queue.empty;
      TemporaryPlay? temporary;
      var position = Duration.zero;
      var tracks = 0;
      var broken = false;
      // 上次確認寫好的狀態，與之後出現過的。
      var states = [describe(queue, temporary, position)];
      final history = <String>[];

      void changed(Queue next, TemporaryPlay? playing) {
        final same = playing == null
            ? temporary == null && queue.current?.id == next.current?.id
            : identical(temporary?.group, playing.group) &&
                  temporary?.index == playing.index;
        if (!same) position = Duration.zero;
        queue = next;
        temporary = playing;
        saver.changed(queue, temporary, position);
        states.add(describe(queue, temporary, position));
      }

      Future<void> heal() async {
        await saver.idle;
        if (broken) await database.customStatement('DROP TRIGGER broken');
        broken = false;
      }

      for (var step = 0; step < 50; step++) {
        final operation = random.nextInt(14);
        history.add('$operation');
        final size = queue.entries.length;
        final at = size == 0 ? 0 : random.nextInt(size);
        final upNext = temporary != null;
        switch (operation) {
          case 0:
            changed(queue.add([track(tracks++)]), temporary);
          case 1:
            changed(
              queue.playNext([track(tracks++)], currentIsUpNext: upNext),
              temporary,
            );
          case 2 when size > 0:
            changed(
              queue.move(at, random.nextInt(size), currentIsUpNext: upNext),
              temporary,
            );
          case 3 when size > 0:
            changed(queue.remove(at, random), temporary);
          case 4 when size > 0:
            // 點一首：結束臨時播放與換目前那首是同一個動作。
            changed(queue, null);
            changed(queue.jumpTo(at), null);
          case 5:
            changed(
              queue.shuffled ? queue.unshuffle() : queue.shuffle(random),
              temporary,
            );
          case 6:
            final group = [
              for (var i = random.nextInt(3); i >= 0; i--) track(tracks++),
            ];
            changed(queue, TemporaryPlay.start(group, previous: temporary));
          case 7 when temporary != null:
            changed(queue, temporary!.next);
          case 8 when random.nextInt(4) == 0:
            changed(queue.clear(), null);
          case 9 || 10:
            position += Duration(seconds: 1 + random.nextInt(8));
            saver.positionChanged(position, now: random.nextBool());
            states.add(describe(queue, temporary, position));
          case 11:
            await heal();
            final (kind, table) = writes[random.nextInt(writes.length)];
            await database.customStatement(
              'CREATE TEMP TRIGGER broken BEFORE $kind ON $table '
              "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
            );
            broken = true;
            failures++;
          case 12:
            // 寫得進去了：下一次進度更新就把缺的補上。
            await heal();
            saver.positionChanged(position, now: true);
            await saver.idle;
            states = [describe(queue, temporary, position)];
          case 13:
            await saver.idle;
            await database.close();
            database = AppDatabase.open(file);
            broken = false;
            restarts++;
            final store = QueueStore(database);
            final saved = await store.load();
            queue = saved?.queue ?? Queue.empty;
            temporary = saved?.temporary;
            position = saved?.position ?? Duration.zero;
            saver = QueueSaver(store, log, saved);
            final loaded = describe(queue, temporary, position);
            expect(
              states,
              contains(loaded),
              reason: 'seed $seed: ${history.join(' ')}',
            );
            states = [loaded];
        }
      }
      await saver.idle;
      await database.close();
    }
    expect(failures, greaterThan(100));
    expect(restarts, greaterThan(100));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
