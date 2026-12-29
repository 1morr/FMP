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

  @override
  Future<void> write(SavedQueue next, {SavedQueue? stored}) async {
    await gate?.future;
    await super.write(next, stored: stored);
  }
}

void main() {
  test('a position jumped back while a write is still going is written '
      'too', () async {
    final dir = Directory.systemTemp.createTempSync('fmp_saver_');
    final log = await Log.open(
      Directory('${dir.path}/logs'),
      minimumLevel: LogLevel.error,
    );
    final database = AppDatabase.open(File('${dir.path}/fmp.sqlite'));
    addTearDown(() async {
      await database.close();
      await log.close();
      dir.deleteSync(recursive: true);
    });
    final store = _GatedStore(database);
    final saver = QueueSaver(store, log, null);
    final queue = Queue.empty.add([
      const Track(
        ref: TrackRef(pluginId: 'p', trackId: 't'),
        title: 'T',
        author: 'A',
      ),
    ]);
    saver.changed(queue, null, Duration.zero);
    await saver.idle;

    final gate = store.gate = Completer<void>();
    saver.positionChanged(const Duration(seconds: 10), now: false);
    await pumpEventQueue();
    // 10 秒那一筆還沒寫完就跳回開頭。
    saver.positionChanged(Duration.zero, now: true);
    gate.complete();
    store.gate = null;
    await saver.idle;

    expect((await store.load())!.position, Duration.zero);
  });
}
