import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/database_upkeep.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/database_backup.dart';
import 'package:fmp/data/playlist_store.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/platform/log_directory.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/common/format.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/scratch_data.dart';
import '../../test/support/shell.dart';
import 'driver.dart';

/// 資料庫的備份與還原（票 064、決定 0167）在真的平台上：
///
/// 1. 量啟動時檢查整個檔要多久，一般大小與快取塞滿的各量 5 次。
/// 2. 昨天備份過的資料庫中間壞掉，開 App：提示用哪一天的備份還原，歌單還在。
/// 3. 播歌時補一次備份（快取塞滿的大小）：一直在播，主 isolate 沒有卡住。
///
///     dart run tool/real_run.dart -d ios --fake integration_test/real_run/backup_run.dart
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the start check, restoring, and a backup while playing', (
    tester,
  ) async {
    await useScratchData(howToRun: 'Run this with tool/real_run.dart --fake.');
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    late final File file;

    await tester.runAsync(() async {
      final data = await appDataDirectory();
      file = await databaseFile(data);
      final database = AppDatabase.open(file);
      final store = PlaylistStore(database);
      final mine = await store.create('自己的歌單', yesterday);
      await store.add(mine, [
        for (var i = 0; i < 1000; i++)
          Track(
            ref: TrackRef(pluginId: 'bilibili', trackId: 'own$i'),
            title: '第 $i 首',
            author: '測試歌手',
          ),
      ], yesterday);

      await _fill(database, history: 10000, cached: 6000);
      await _measure('typical', file);
      final log = await Log.open(logDirectory(data), minimumLevel: .debug);
      await DatabaseUpkeep(
        file,
        database,
        log,
        now: () => yesterday,
      ).backUpIfDue();
      await _fill(database, history: 0, cached: 242000);
      await _measure('full cache', file);
      await database.close();
      await log.close();

      final handle = file.openSync(mode: FileMode.append);
      for (var at = 40960; at < 400000; at += 4096) {
        handle
          ..setPositionSync(at)
          ..writeFromSync(List.filled(4096, 0xAB));
      }
      handle.closeSync();
    });

    final run = await RealRun.launch(tester, keepData: true);
    expect(
      find.text(t.toast.databaseRestored(date: formatDate(yesterday))),
      findsOneWidget,
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    await tester.runAsync(() async {
      final store = container.read(playlistStoreProvider)!;
      final [mine] = await store.all();
      expect((mine.name, mine.trackCount), ('自己的歌單', 1000));
      final read = Stopwatch()..start();
      final tracks = await store.tracks(mine.ref);
      _report('read 1,000 songs: ${read.elapsedMilliseconds} ms');
      final move = Stopwatch()..start();
      await store.moveTracks(mine.ref, [tracks.last.ref]);
      _report('move one song: ${move.elapsedMilliseconds} ms');
    });

    await openSearch(tester);
    await tester.enterText(find.byType(TextField), 'lofi');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(find.byTooltip(t.queue.more));
    await playSearchResult(tester, searchResultAt(0));
    await run.waitForStatus(PlaybackStatus.playing);
    await run.wait(const Duration(seconds: 3));

    await tester.runAsync(() async {
      final database = container.read(appDatabaseProvider)!;
      await _fill(database, history: 0, cached: 242000);
      // 開 App 時的那次備份改成昨天的，像 App 開過夜。
      final backups = DatabaseBackups(databaseBackupDirectory(file));
      final latest = backups.list().first;
      final day = yesterday
          .toUtc()
          .toIso8601String()
          .split('T')
          .first
          .replaceAll('-', '');
      await latest.file.rename(
        latest.file.path.replaceFirst(RegExp(r'-\d{8}T'), '-${day}T'),
      );

      Future<({int gap, bool playing, Duration moved})> watch(
        Future<void> Function() during,
      ) async {
        final since = Stopwatch()..start();
        var last = 0;
        var gap = 0;
        var playing = true;
        final beat = Timer.periodic(const Duration(milliseconds: 4), (_) {
          final now = since.elapsedMilliseconds;
          gap = math.max(gap, now - last);
          last = now;
          playing &=
              container.read(playbackProvider)?.status ==
              PlaybackStatus.playing;
        });
        final from = container.read(playbackProvider)!.position;
        await during();
        beat.cancel();
        return (
          gap: gap,
          playing: playing,
          moved: container.read(playbackProvider)!.position - from,
        );
      }

      final idle = await watch(
        () => Future<void>.delayed(const Duration(seconds: 2)),
      );
      final took = Stopwatch();
      final busy = await watch(() async {
        took.start();
        await container.read(databaseUpkeepProvider)!.backUpIfDue();
        took.stop();
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      _report(
        'without a backup: longest main isolate gap ${idle.gap} ms, '
        'played ${idle.moved.inMilliseconds} ms',
      );
      _report(
        'backup while playing (${_mb(file)}): ${took.elapsedMilliseconds} ms, '
        'longest main isolate gap ${busy.gap} ms, '
        'played ${busy.moved.inMilliseconds} ms, '
        'made ${_mb(backups.list().first.file)}',
      );
      expect(backups.list(), hasLength(3));
      expect(busy.playing, isTrue);
    });
    await run.step('played-through');
  });
}

String _mb(File file) => '${(file.lengthSync() / 1e6).toStringAsFixed(1)} MB';

void _report(String line) {
  // ignore: avoid_print -- 量到的數字留在實跑的輸出裡。
  print('[measure] $line');
}

/// 檢查整個檔 5 次。
Future<void> _measure(String name, File file) async {
  final times = <int>[];
  for (var i = 0; i < 5; i++) {
    final watch = Stopwatch()..start();
    final check = await checkDatabaseFile(file);
    times.add(watch.elapsedMilliseconds);
    expect(check.state, DatabaseFileState.healthy);
  }
  _report('start check, $name (${_mb(file)}): $times ms');
}

/// 塞進像真的那麼長的播放紀錄與遠端歌單快取。
Future<void> _fill(
  AppDatabase database, {
  required int history,
  required int cached,
}) async {
  const cover = "'https://img.example.com/' || printf('%060d', n)";
  const track =
      "'songs', printf('%012d', n), "
      "printf('一個不算短的歌名，像影片標題那樣長 %d', n), '測試歌手', 200000, "
      "$cover || '.webp', $cover || '-large.webp', 1234, 1, "
      "'https://example.com/video/' || printf('%012d', n)";
  const columns =
      'plugin_id, track_id, title, author, duration_ms, cover_url, '
      'cover_large_url, play_count, part_count, url';
  String numbers(int count) =>
      'WITH RECURSIVE c(n) AS '
      '(SELECT 0 UNION ALL SELECT n + 1 FROM c WHERE n < ${count - 1}) ';
  if (history > 0) {
    await database.customStatement(
      'INSERT INTO play_history_entries ($columns, played_at) '
      '${numbers(history)} SELECT $track, n FROM c',
    );
  }
  await database.customStatement('DELETE FROM cached_playlist_tracks');
  await database.customStatement(
    'INSERT INTO cached_playlist_tracks ($columns, playlist_id, position) '
    "${numbers(cached)} SELECT $track, 'list' || (n / 10000), n % 10000 FROM c",
  );
}
