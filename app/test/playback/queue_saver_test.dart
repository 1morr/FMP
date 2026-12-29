import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/queue_saver.dart';

/// 真的資料庫，寫入可以卡在半路。
class _GatedStore extends QueueStore {
  _GatedStore(super.database);

  Completer<void>? gate;

  /// 還要失敗幾次。
  int failures = 0;
  int attempts = 0;

  @override
  Future<void> write(SavedQueue next, {SavedQueue? stored}) async {
    attempts++;
    await gate?.future;
    if (failures > 0) {
      failures--;
      throw StateError('disk full');
    }
    await super.write(next, stored: stored);
  }
}

void main() {
  late Directory dir;
  late Log log;
  late AppDatabase database;
  late _GatedStore store;
  late QueueSaver saver;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('fmp_saver_');
    log = await Log.open(
      Directory('${dir.path}/logs'),
      minimumLevel: LogLevel.error,
    );
    database = AppDatabase.open(File('${dir.path}/fmp.sqlite'));
    store = _GatedStore(database);
    saver = QueueSaver(store, log, null);
    saver.changed(
      Queue.empty.add([
        const Track(
          ref: TrackRef(pluginId: 'p', trackId: 't'),
          title: 'T',
          author: 'A',
        ),
      ]),
      null,
      Duration.zero,
    );
    await saver.idle;
  });
  tearDown(() async {
    await database.close();
    await log.close();
    dir.deleteSync(recursive: true);
  });

  /// 寫 10 秒那一筆，停在半路。
  Future<Completer<void>> writingTenSeconds() async {
    final gate = store.gate = Completer<void>();
    saver.positionChanged(const Duration(seconds: 10), now: false);
    await pumpEventQueue();
    return gate;
  }

  Future<void> finish(Completer<void> gate) async {
    gate.complete();
    store.gate = null;
    await saver.idle;
  }

  Future<Duration> saved() async => (await store.load())!.position;

  test('a position jumped back while a write is still going is written '
      'too', () async {
    final gate = await writingTenSeconds();
    // 10 秒那一筆還沒寫完就跳回開頭。
    saver.positionChanged(Duration.zero, now: true);
    await finish(gate);

    expect(await saved(), Duration.zero);
  });

  for (final (name, seconds, now) in [
    ('played on to 11 s', 11, false),
    ('paused at 10 s', 10, true),
  ]) {
    test('when the write of 10 s fails, what came in meanwhile ($name) is '
        'written', () async {
      store.failures = 1;
      final gate = await writingTenSeconds();
      saver.positionChanged(Duration(seconds: seconds), now: now);
      await finish(gate);

      expect(await saved(), Duration(seconds: seconds));
    });
  }

  test('a disk that stays full is not retried over and over, and is logged '
      'once', () async {
    store
      ..failures = 1000
      ..attempts = 0;
    final gate = await writingTenSeconds();
    saver.positionChanged(const Duration(seconds: 11), now: false);
    await finish(gate);
    await pumpEventQueue(times: 100);

    // 原本那一筆，加上補排的一次。
    expect(store.attempts, 2);
    await log.close();
    final text = File('${dir.path}/logs/${Log.fileName}').readAsStringSync();
    expect('Saving the queue failed'.allMatches(text), hasLength(1));
    log = await Log.open(
      Directory('${dir.path}/logs'),
      minimumLevel: LogLevel.error,
    );
  });
}
