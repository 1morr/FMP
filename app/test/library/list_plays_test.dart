import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/played_list.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/library/list_plays.dart';

/// 整份播的次數（決定 0170）：照次數排，重開 App 還在。
void main() {
  late AppDatabase database;
  late Directory dir;
  late Log log;
  late DateTime now;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    dir = Directory.systemTemp.createTempSync('fmp_list_plays_');
    log = await Log.open(dir, minimumLevel: LogLevel.debug);
    now = DateTime(2026, 12, 31, 9);
  });
  tearDown(() async {
    await database.close();
    await log.close();
    dir.deleteSync(recursive: true);
  });

  const ChartRef hot = (pluginId: 'p', chartId: 'hot');
  const ChartRef same = (pluginId: 'p', chartId: 'x');
  const playlist = RemotePlaylistRef(pluginId: 'p', playlistId: 'x');

  ProviderContainer open({bool withDatabase = true}) {
    final c = ProviderContainer(
      overrides: [
        logProvider.overrideWithValue(log),
        if (withDatabase) appDatabaseProvider.overrideWithValue(database),
        listPlaysClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    c.listen(listPlaysProvider, (_, _) {});
    return c;
  }

  Future<List<(Object, int)>> read(ProviderContainer c) async {
    await c.read(listPlaysProvider.notifier).idle;
    return [
      for (final PlayedList(:list, :plays) in c.read(listPlaysProvider)!)
        (list, plays),
    ];
  }

  void play(ProviderContainer c, Object list, {String title = 'T'}) {
    now = now.add(const Duration(minutes: 1));
    c
        .read(listPlaysProvider.notifier)
        .record(list, title: title, coverUrl: 'https://img.example.com/$title');
  }

  test('the most played comes first, then the latest; it is the same after '
      'a restart', () async {
    final c = open();
    for (final list in [playlist, hot, same, hot]) {
      play(c, list);
    }
    // 同一個 id 的榜與歌單是兩份。
    const expected = [(hot, 2), (same, 1), (playlist, 1)];
    expect(await read(c), expected);
    expect(await read(open()), expected);
  });

  test('plays from before the saved ones are read still count', () async {
    final first = open();
    play(first, hot, title: 'old');
    await first.read(listPlaysProvider.notifier).idle;

    final c = open();
    expect(c.read(listPlaysProvider), isNull);
    play(c, hot, title: 'new');
    expect(await read(c), [(hot, 2)]);
    final again = open();
    expect(await read(again), [(hot, 2)]);
    final saved = again.read(listPlaysProvider)!.single;
    expect(saved.title, 'new');
    expect(saved.coverUrl, 'https://img.example.com/new');
    expect(saved.lastPlayedAt, now);
  });

  test('a list that is gone is forgotten, also after a restart; the chart '
      'with the same id stays', () async {
    final c = open();
    for (final list in [playlist, playlist, same]) {
      play(c, list);
    }
    c.read(listPlaysProvider.notifier).forget(playlist);
    expect(await read(c), [(same, 1)]);
    expect(await read(open()), [(same, 1)]);

    // 又出現了就從頭算。
    play(c, playlist);
    expect(await read(c), [(playlist, 1), (same, 1)]);
  });

  test('forgotten before the saved ones are read', () async {
    final first = open();
    play(first, playlist);
    play(first, hot);
    await first.read(listPlaysProvider.notifier).idle;

    final c = open();
    expect(c.read(listPlaysProvider), isNull);
    c.read(listPlaysProvider.notifier).forget(playlist);
    expect(await read(c), [(hot, 1)]);
    expect(await read(open()), [(hot, 1)]);
  });

  test('a kind this version does not know is left out, not lost', () async {
    await database.customStatement(
      "INSERT INTO list_plays VALUES ('later', 'p', 'x', 'T', NULL, NULL, 9, 1)",
    );
    final c = open();
    play(c, hot);
    expect(await read(c), [(hot, 1)]);
    expect(await database.select(database.listPlays).get(), hasLength(2));
  });

  test('a row that cannot be read is left out, the others stay '
      '(issue 79)', () async {
    final first = open();
    play(first, hot);
    play(first, playlist);
    await first.read(listPlaysProvider.notifier).idle;
    await database.customStatement(
      "UPDATE list_plays SET plays = 'many' WHERE kind = 'playlist'",
    );

    final c = open();
    expect(await read(c), [(hot, 1)]);
    // 再播一次就蓋好。
    play(c, playlist);
    await c.read(listPlaysProvider.notifier).idle;
    expect(await read(open()), [(playlist, 1), (hot, 1)]);
  });

  test('own playlists are counted too', () async {
    const own = LocalPlaylistRef(3);
    final c = open();
    play(c, own);
    play(c, own);
    play(c, hot);
    await c.read(listPlaysProvider.notifier).idle;
    expect(await read(open()), [(own, 2), (hot, 1)]);
  });

  test('without a database it only counts until the app closes', () async {
    final c = open(withDatabase: false);
    play(c, hot);
    expect(await read(c), [(hot, 1)]);
    expect(await read(open(withDatabase: false)), isEmpty);
  });

  test('when nothing can be read or written it still counts, and the log '
      'says so without the title', () async {
    await database.customStatement('DROP TABLE list_plays');
    final c = open();
    play(c, hot, title: 'SecretTitle');
    expect(await read(c), [(hot, 1)]);
    await log.close();
    final text = dir
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.readAsStringSync())
        .join();
    log = await Log.open(dir, minimumLevel: LogLevel.debug);
    expect(text, contains('Saving the list plays failed'));
    expect(text, isNot(contains('SecretTitle')));
  });
}
