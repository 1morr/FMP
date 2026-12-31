import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/database_upkeep.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/app/storage_notice.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/database_backup.dart';
import 'package:fmp/data/playlist_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/track.dart';

import '../drift/app_database/generated/schema.dart';

/// 資料庫的備份與還原（決定 0167），照 `main`：[openStorage] 開檔、
/// [DatabaseUpkeep] 備份。
void main() {
  late Directory dir;
  late Log log;
  late DateTime now;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('fmp_backup_');
    log = await Log.open(
      Directory('${dir.path}/logs'),
      minimumLevel: LogLevel.debug,
    );
    now = DateTime.now();
  });
  tearDown(() async {
    await log.close();
    dir.deleteSync(recursive: true);
  });

  File file() => File('${dir.path}/fmp.sqlite');
  Directory folder() => Directory('${dir.path}/backups');
  List<String> namesIn(Directory where) => where.existsSync()
      ? ([
          for (final f in where.listSync().whereType<File>())
            f.uri.pathSegments.last,
        ]..sort())
      : const [];
  List<String> asides() => [
    for (final name in namesIn(dir))
      if (name.contains('.unreadable-')) name,
  ];
  List<DatabaseBackup> backups() => DatabaseBackups(folder()).list();

  Future<Storage> launch() => openStorage(file(), log, now: () => now);
  DatabaseUpkeep upkeep(AppDatabase database) =>
      DatabaseUpkeep(file(), database, log, now: () => now);
  Future<List<String>> playlists(AppDatabase database) async => [
    for (final p in await PlaylistStore(database).all())
      '${p.name}:${p.trackCount}',
  ];
  Future<void> addPlaylist(AppDatabase database, String name) async {
    final store = PlaylistStore(database);
    final playlist = await store.create(name, now);
    await store.add(playlist, [
      Track(
        ref: TrackRef(pluginId: 'p', trackId: name),
        title: 'SecretTitle',
        author: 'A',
      ),
    ], now);
  }

  /// 開 App、加一張歌單、備份、關掉。
  Future<void> dayWith(String name) async {
    final storage = await launch();
    await addPlaylist(storage.database!, name);
    await upkeep(storage.database!).backUpIfDue();
    await storage.database!.close();
  }

  /// 改了之後的檔案時間照假的時鐘。
  void touched(DateTime at) => file().setLastModifiedSync(at);

  /// 弄壞檔案中間的頁，檔頭是好的：不讀到那裡看不出來。
  void breakPages(File target) {
    final bytes = target.readAsBytesSync();
    final size = bytes[16] << 8 | bytes[17];
    for (var i = size; i < bytes.length; i++) {
      bytes[i] = 0xAB;
    }
    target.writeAsBytesSync(bytes);
  }

  group('backing up', () {
    test('the first time, then once a day when something changed', () async {
      final storage = await launch();
      final database = storage.database!;
      addTearDown(database.close);
      final care = upkeep(database);
      final today = DateTime(2026, 12, 30, 9);
      now = today;
      await care.backUpIfDue();
      expect(backups().map((b) => b.number), [1]);

      // 同一天再改也不再備份。
      now = DateTime(2026, 12, 30, 23);
      touched(now);
      await care.backUpIfDue();
      expect(backups(), hasLength(1));

      // App 沒關，換日之後切回來。
      now = DateTime(2026, 12, 31, 1);
      await care.backUpIfDue();
      expect(backups().map((b) => b.number), [2, 1]);

      // 換日但沒改過。
      now = DateTime(2027, 1, 2);
      await care.backUpIfDue();
      expect(backups(), hasLength(2));
    });

    test('keeps the latest seven, by number and not by the clock', () async {
      final storage = await launch();
      final database = storage.database!;
      addTearDown(database.close);
      final care = upkeep(database);
      for (var day = 1; day <= 9; day++) {
        // 第 5 天時鐘跑到未來，之後調回來。
        now = day == 5 ? DateTime(2030) : DateTime(2026, 12, day);
        touched(now);
        await care.backUpIfDue();
      }
      expect(backups().map((b) => b.number), [9, 8, 7, 6, 5, 4, 3]);
    });

    test('leaves out what can be fetched again, keeps everything '
        'else', () async {
      final storage = await launch();
      final database = storage.database!;
      addTearDown(database.close);
      await addPlaylist(database, 'mine');
      await SettingsStore(database).write('k', 'v');
      await database.customStatement(
        "INSERT INTO recommendation_snapshots VALUES ('p', 1)",
      );
      await upkeep(database).backUpIfDue();

      final copy = AppDatabase(NativeDatabase(backups().single.file));
      addTearDown(copy.close);
      expect(await playlists(copy), ['mine:1']);
      expect(await SettingsStore(copy).load(), {'k': 'v'});
      expect(await copy.select(copy.recommendationSnapshots).get(), isEmpty);
      // 原本的那份不動。
      expect(
        await database.select(database.recommendationSnapshots).get(),
        hasLength(1),
      );
    });

    test('a backup that fails keeps the earlier ones and leaves nothing '
        'half done', () async {
      await dayWith('a');
      final store = DatabaseBackups(folder(), keep: 1);
      final before = namesIn(folder());
      File('${folder().path}/fmp-000009-20261230T000000Z.sqlite.partial')
          .writeAsStringSync('left over');
      File('${folder().path}/notes.txt').writeAsStringSync('not ours');

      await expectLater(
        store.take((to) async => to.writeAsStringSync('junk ' * 999), now),
        throwsA(anything),
      );
      expect(namesIn(folder()), [...before, 'notes.txt']);
      await expectLater(
        store.take((_) async => throw const FileSystemException('full'), now),
        throwsA(isA<FileSystemException>()),
      );
      expect(namesIn(folder()), [...before, 'notes.txt']);
    });

    test('a folder that cannot be made is only logged', () async {
      final storage = await launch();
      addTearDown(storage.database!.close);
      File(folder().path).writeAsStringSync('in the way');
      await upkeep(storage.database!).backUpIfDue();
      await log.close();
      expect(
        File('${dir.path}/logs/${Log.fileName}').readAsStringSync(),
        contains('ERROR Backing up the database failed'),
      );
    });
  });

  group('restoring', () {
    test('a file with a broken page in the middle comes back from the latest '
        'backup; the broken file stays', () async {
      now = DateTime(2026, 12, 29, 9);
      await dayWith('a');
      now = DateTime(2026, 12, 30, 9);
      touched(now);
      await dayWith('b');
      breakPages(file());
      final broken = file().readAsBytesSync();

      now = DateTime(2026, 12, 31, 9);
      final storage = await launch();
      addTearDown(storage.database!.close);

      expect(await playlists(storage.database!), ['b:1', 'a:1']);
      final notice = storage.notice! as DatabaseRestored;
      expect(notice.takenAt.toLocal(), DateTime(2026, 12, 30, 9));
      expect(File('${dir.path}/${asides().single}').readAsBytesSync(), broken);
      expect(namesIn(dir), isNot(contains('fmp.sqlite.restoring')));
      // 之後照常寫得進去、開得起來。
      await addPlaylist(storage.database!, 'c');
      await storage.database!.close();
      final again = await launch();
      addTearDown(again.database!.close);
      expect(again.notice, isNull);
      expect(await playlists(again.database!), ['c:1', 'b:1', 'a:1']);
      await log.close();
      final text = File('${dir.path}/logs/${Log.fileName}').readAsStringSync();
      expect(text, contains(RegExp(r'Restored .* \(\d+ bytes\)')));
      expect(text, isNot(contains('SecretTitle')));
    });

    test('damage only in the songs, which starting does not read, is found '
        'all the same', () async {
      final storage = await launch();
      final store = PlaylistStore(storage.database!);
      final playlist = await store.create('long', now);
      await store.add(playlist, [
        for (var i = 0; i < 500; i++)
          Track(
            ref: TrackRef(pluginId: 'p', trackId: '$i'),
            title: 'SecretTitle',
            author: 'A',
          ),
      ], now);
      await upkeep(storage.database!).backUpIfDue();
      await storage.database!.close();

      // 只弄壞存歌的那幾頁。
      final bytes = file().readAsBytesSync();
      final size = bytes[16] << 8 | bytes[17];
      var broken = 0;
      for (var at = size; at < bytes.length; at += size) {
        final page = bytes.sublist(at, at + size);
        if (!String.fromCharCodes(page).contains('SecretTitle')) continue;
        bytes.fillRange(at, at + size, 0xAB);
        broken++;
      }
      expect(broken, greaterThan(3));
      file().writeAsBytesSync(bytes);
      // 照原本的開法看不出來。
      final unaware = AppDatabase.open(file());
      expect(await unaware.storedSchemaVersion(), AppDatabase.version);
      expect(await SettingsStore(unaware).load(), isEmpty);
      await unaware.close();

      final restored = await launch();
      addTearDown(restored.database!.close);
      expect(restored.notice, isA<DatabaseRestored>());
      expect(await playlists(restored.database!), ['long:500']);
    });

    test('a backup that is broken too is skipped for the one before', () async {
      now = DateTime(2026, 12, 29, 9);
      await dayWith('a');
      now = DateTime(2026, 12, 30, 9);
      touched(now);
      await dayWith('b');
      breakPages(backups().first.file);
      file().writeAsStringSync('not a database ' * 100);

      final storage = await launch();
      addTearDown(storage.database!.close);
      expect(await playlists(storage.database!), ['a:1']);
      expect(
        (storage.notice! as DatabaseRestored).takenAt.toLocal(),
        DateTime(2026, 12, 29, 9),
      );
      expect(backups(), hasLength(2));
    });

    test('only when no backup can be used it starts empty', () async {
      await dayWith('a');
      breakPages(backups().single.file);
      breakPages(file());

      final storage = await launch();
      addTearDown(storage.database!.close);
      expect(await playlists(storage.database!), isEmpty);
      expect(storage.notice, isA<DatabaseReset>());
      expect(asides(), hasLength(1));
      expect(backups(), hasLength(1));
    });

    for (final (what, lose) in [
      ('missing', () => file().deleteSync()),
      ('empty', () => file().writeAsBytesSync(const [])),
    ]) {
      test('a $what file with a backup beside it is restored, one without is '
          'a new start', () async {
        await dayWith('a');
        lose();
        final storage = await launch();
        expect(await playlists(storage.database!), ['a:1']);
        expect(storage.notice, isA<DatabaseRestored>());
        await storage.database!.close();

        folder().deleteSync(recursive: true);
        lose();
        final fresh = await launch();
        addTearDown(fresh.database!.close);
        expect(await playlists(fresh.database!), isEmpty);
        expect(fresh.notice, isNull);
      });
    }

    test('a journal left by the lost file is moved away, not played into '
        'the restored one', () async {
      await dayWith('a');
      file().deleteSync();
      File('${file().path}-journal').writeAsStringSync('stale');

      final storage = await launch();
      addTearDown(storage.database!.close);
      expect(await playlists(storage.database!), ['a:1']);
      expect(asides().single, endsWith('-journal'));
    });

    test('a good file is never restored, also without its journal, or when '
        'only the queue does not add up', () async {
      await dayWith('a');
      final first = await launch();
      await addPlaylist(first.database!, 'later');
      await first.database!.customStatement(
        "INSERT INTO queue_states VALUES (0, 9, 1, 0, 'off', 0)",
      );
      await first.database!.close();

      final storage = await launch();
      addTearDown(storage.database!.close);
      expect(storage.notice, isA<QueueUnreadable>());
      expect(await playlists(storage.database!), ['later:1', 'a:1']);
    });

    test('a file that cannot be opened for another reason is left alone, '
        'also with a backup', () async {
      await dayWith('a');
      final before = file().readAsBytesSync();
      await Process.run('chmod', ['000', file().path]);
      final storage = await launch();
      await Process.run('chmod', ['644', file().path]);
      expect(storage.notice, isA<DatabaseUnavailable>());
      expect(file().readAsBytesSync(), before);
      expect(asides(), isEmpty);
    });

    test('when the backup cannot be copied out the broken file stays in '
        'place', () async {
      await dayWith('a');
      breakPages(file());
      final before = file().readAsBytesSync();
      Directory('${file().path}.restoring').createSync();

      final storage = await launch();
      expect(storage.notice, isA<DatabaseUnavailable>());
      expect(file().readAsBytesSync(), before);
      expect(asides(), isEmpty);
    });

    test('only the two latest broken files are kept, with their '
        'journals', () async {
      await dayWith('a');
      for (var n = 1; n <= 3; n++) {
        now = DateTime.utc(2026, 12, n, 9);
        file().writeAsStringSync('broken $n ' * 200);
        await (await launch()).database!.close();
        // 無效的 journal 會被 SQLite 自己刪掉，所以事後補上。
        File('${dir.path}/${asides().last}-journal').writeAsStringSync('$n');
      }
      expect(asides(), [
        'fmp.sqlite.unreadable-20261202T090000Z',
        'fmp.sqlite.unreadable-20261202T090000Z-journal',
        'fmp.sqlite.unreadable-20261203T090000Z',
        'fmp.sqlite.unreadable-20261203T090000Z-journal',
      ]);

      // 時鐘調回去：剛留下的那份還是留著。
      now = DateTime.utc(2020);
      file().writeAsStringSync('broken again ' * 200);
      await (await launch()).database!.close();
      expect(asides().first, 'fmp.sqlite.unreadable-20200101T000000Z');
      expect(asides(), hasLength(3));
    });
  });

  group('upgrading', () {
    Future<void> oldDatabase() async {
      final old = await SchemaVerifier(GeneratedHelper()).schemaAt(9);
      old.rawDatabase
        ..execute("INSERT INTO setting_entries VALUES ('k', 'v')")
        ..execute('VACUUM INTO ?', [file().path]);
      old.close();
    }

    test('backs up the old version first, which can be restored '
        'later', () async {
      await oldDatabase();
      final storage = await launch();
      expect(storage.notice, isNull);
      expect(storage.settings, {'k': 'v'});
      await storage.database!.close();
      expect((await checkDatabaseFile(backups().single.file)).version, 9);

      breakPages(file());
      final restored = await launch();
      addTearDown(restored.database!.close);
      expect(restored.notice, isA<DatabaseRestored>());
      expect(restored.settings, {'k': 'v'});
      expect(await playlists(restored.database!), isEmpty);
    });

    test('when that backup fails it does not upgrade and changes '
        'nothing', () async {
      await oldDatabase();
      final before = file().readAsBytesSync();
      File(folder().path).writeAsStringSync('in the way');
      final storage = await launch();
      expect(storage.database, isNull);
      expect(storage.notice, isA<DatabaseUnavailable>());
      expect(file().readAsBytesSync(), before);
    });
  });
}
