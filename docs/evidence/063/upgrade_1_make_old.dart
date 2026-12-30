// 用 main 的程式（schema 6）建一份有佇列、設定、搜尋紀錄、臨時播放與榜的資料庫。
// 資料全是假的。跑法見 README.md。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/chart_store.dart';
import 'package:fmp/data/queue_store.dart';
import 'package:fmp/data/search_history_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';

void main() {
  test('make a database with the old schema', () async {
    final dir = Directory(Platform.environment['OUT']!);
    final log = await Log.open(
      Directory('${dir.path}/logs'),
      minimumLevel: LogLevel.debug,
    );
    final file = File('${dir.path}/old.sqlite');
    final database = (await openStorage(file, log)).database!;
    expect(await database.storedSchemaVersion(), 6);
    Track track(int i) => Track(
      ref: TrackRef(pluginId: 'bilibili', trackId: 'BV1fake${1000 + i}'),
      title: '假的歌 $i',
      author: '作者 $i',
      duration: i.isEven ? Duration(seconds: 100 + i) : null,
      coverUrl: i % 3 == 0 ? null : 'https://img.example.com/$i.jpg',
      coverLargeUrl: i % 3 == 0 ? null : 'https://img.example.com/$i-l.jpg',
      playCount: 1000 * i,
      partCount: i % 5 == 0 ? 4 : 1,
      url: 'https://example.com/$i',
    );
    final queue = Queue.empty
        .add([for (var i = 0; i < 40; i++) track(i)])
        .jumpTo(7)
        .withRepeat(Repeat.all);
    await QueueStore(database).write(
      SavedQueue(
        queue,
        const Duration(seconds: 83),
        temporary: TemporaryPlay.start([track(100), track(101)], start: 1),
      ),
    );
    final settings = SettingsStore(database);
    await settings.write('appearance.theme', 'dark');
    await settings.write('playback.volume', '0.42');
    final searches = SearchHistoryStore(database);
    for (var i = 0; i < 12; i++) {
      await searches.record('假的搜尋 $i', DateTime.utc(2026, 12, 1, 0, i));
    }
    await ChartStore(database).save(
      'bilibili',
      Chart(
        tracks: [for (var i = 0; i < 20; i++) track(200 + i)],
        fetchedAt: DateTime.utc(2026, 12, 30),
      ),
    );
    await database.close();
    await log.close();
  });
}
