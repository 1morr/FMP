import 'dart:async';
import 'dart:convert';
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
import 'package:fmp/data/database_lock.dart';
import 'package:fmp/data/playlist_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/track.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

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

  String logText() =>
      File('${dir.path}/logs/${Log.fileName}').readAsStringSync();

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
      expect(namesIn(dir), isNot(contains(contains('.restoring'))));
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
      // 鎖的檔已經在，資料夾唯讀：鎖得住、讀得到備份，複本寫不出來。
      File('${file().path}.lock').createSync();
      await Process.run('chmod', ['555', dir.path]);
      final storage = await launch();
      await Process.run('chmod', ['755', dir.path]);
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

      // 備份寫到一半失敗：SQLite 的錯誤帶著複本的路徑。
      File(folder().path).deleteSync();
      folder().createSync();
      await Process.run('chmod', ['555', folder().path]);
      expect((await launch()).notice, isA<DatabaseUnavailable>());
      await Process.run('chmod', ['755', folder().path]);
      expect(file().readAsBytesSync(), before);

      // log 只有錯誤碼，沒有路徑（裡面有使用者名稱）。
      await log.close();
      expect(logText(), contains(RegExp(r'OS error \d+')));
      expect(logText(), contains(RegExp(r'SQLite code \d+')));
      expect(logText(), isNot(contains(dir.path)));
    });
  });

  /// 兩天各一份備份，之後的測試在 12 月 30 日。
  Future<void> twoDays() async {
    now = DateTime(2026, 12, 28, 9);
    await dayWith('mon');
    now = DateTime(2026, 12, 29, 9);
    touched(now);
    await dayWith('tue');
    now = DateTime(2026, 12, 30, 9);
  }

  void setVersion(File target, int version) => sqlite3.open(target.path)
    ..userVersion = version
    ..close();

  int versionOf(File target) {
    final database = sqlite3.open(target.path);
    try {
      return database.userVersion;
    } finally {
      database.close();
    }
  }

  group('two Apps at once', () {
    /// 另一個行程拿著鎖，直到 [Process.stdin] 收到一行。
    Future<Process> holder() async {
      final script = File('${dir.path}/hold.dart')
        ..writeAsStringSync('''
import 'dart:io';
void main(List<String> args) {
  final file = File(args.single).openSync(mode: FileMode.append)
    ..lockSync(FileLock.exclusive);
  print('held');
  stdin.readLineSync();
  file.closeSync();
}
''');
      final process = await Process.start(
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/dart-sdk/bin/dart',
        [script.path, '${file().path}.lock'],
      );
      addTearDown(process.kill);
      await process.stdout
          .transform(utf8.decoder)
          .firstWhere((line) => line.contains('held'));
      return process;
    }

    test('opening a damaged file twice restores the latest backup once, and '
        'both see it', () async {
      await twoDays();
      // 大一點，複製與檢查才會重疊。
      final big = sqlite3.open(backups().first.file.path)
        ..execute(
          "INSERT INTO setting_entries VALUES ('big', hex(zeroblob(5000000)))",
        );
      big.close();
      breakPages(file());
      final broken = file().readAsBytesSync();

      for (var round = 0; round < 8; round++) {
        for (final name in asides()) {
          File('${dir.path}/$name').deleteSync();
        }
        file().writeAsBytesSync(broken);
        final opened = await Future.wait([
          launch(),
          Future.delayed(Duration(milliseconds: round * 4), launch),
        ]);
        for (final storage in opened) {
          expect(await playlists(storage.database!), ['tue:1', 'mon:1']);
        }
        expect(asides(), hasLength(1), reason: 'round $round');
        final notices = [for (final s in opened) ?s.notice];
        expect(
          (notices.single as DatabaseRestored).takenAt.toLocal(),
          DateTime(2026, 12, 29, 9),
        );
        for (final storage in opened) {
          await storage.database!.close();
        }
      }
    });

    test('while another process replaces the file this one waits, then takes '
        'what it finds', () async {
      await twoDays();
      final good = file().readAsBytesSync();
      breakPages(file());
      final other = await holder();
      final opening = launch();
      var done = false;
      unawaited(opening.then((_) => done = true));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(done, isFalse);
      expect(asides(), isEmpty);

      // 另一個 App 弄好了才放開。
      file().writeAsBytesSync(good);
      other.stdin.writeln();
      final storage = await opening;
      addTearDown(storage.database!.close);
      expect(storage.notice, isNull);
      expect(await playlists(storage.database!), ['tue:1', 'mon:1']);
      expect(asides(), isEmpty);
    });

    test('a lock that never comes free leaves everything alone', () async {
      await twoDays();
      breakPages(file());
      final before = file().readAsBytesSync();
      await holder();
      final storage = await launch();
      expect(storage.notice, isA<DatabaseUnavailable>());
      expect(file().readAsBytesSync(), before);
      expect(asides(), isEmpty);
      await expectLater(
        DatabaseLock.hold(file(), () async {}, patience: Duration.zero),
        throwsA(isA<DatabaseBusy>()),
      );
    });

    test('a good file opens without waiting for the lock', () async {
      await twoDays();
      await holder();
      final storage = await launch();
      addTearDown(storage.database!.close);
      expect(storage.notice, isNull);
    });

    test('backing up at the same moment makes one backup', () async {
      final storage = await launch();
      addTearDown(storage.database!.close);
      await Future.wait([
        upkeep(storage.database!).backUpIfDue(),
        upkeep(storage.database!).backUpIfDue(),
      ]);
      expect(backups().map((b) => b.number), [1]);
      await log.close();
      expect(logText(), isNot(contains('failed')));
    });

    test('when the broken file cannot be moved, its journal goes back '
        'too', () async {
      await dayWith('a');
      // 主檔改不了名，和 Windows 上另一個 App 還開著它一樣。
      breakPages(file());
      final before = file().readAsBytesSync();
      File('${file().path}-wal').writeAsStringSync('side file');
      await Process.run('chflags', ['uchg', file().path]);
      final storage = await launch();
      await Process.run('chflags', ['nouchg', file().path]);
      expect(storage.notice, isA<DatabaseUnavailable>());
      expect(file().readAsBytesSync(), before);
      expect(namesIn(dir), contains('fmp.sqlite-wal'));
      expect(asides(), isEmpty);
      expect(namesIn(dir), isNot(contains(contains('.restoring'))));
    }, skip: Platform.isMacOS ? false : 'chflags is on macOS only');
  });

  group('after going back to an older App', () {
    test('a damaged file with only newer backups is left alone, and the '
        'notice says to update', () async {
      await twoDays();
      for (final target in [file(), for (final b in backups()) b.file]) {
        setVersion(target, AppDatabase.version + 1);
      }
      breakPages(file());
      final before = file().readAsBytesSync();
      final storage = await launch();
      expect(storage.database, isNull);
      expect(storage.notice, isA<DatabaseFromNewerApp>());
      expect(file().readAsBytesSync(), before);
      expect(asides(), isEmpty);
      expect(backups(), hasLength(2));
      expect(namesIn(dir), isNot(contains(contains('.restoring'))));
    });

    test('newer backups are not rotated away', () async {
      await twoDays();
      for (final b in backups()) {
        setVersion(b.file, AppDatabase.version + 1);
      }
      final storage = await launch();
      addTearDown(storage.database!.close);
      final care = upkeep(storage.database!);
      for (var day = 1; day <= 9; day++) {
        now = DateTime(2027, 1, day, 9);
        touched(now);
        await care.backUpIfDue();
      }
      expect(backups().map((b) => b.number), [11, 10, 9, 8, 7, 6, 5, 2, 1]);
      expect(versionOf(backups().last.file), AppDatabase.version + 1);
    });
  });

  group('backups that cannot be read or deleted', () {
    test('an unreadable newest backup falls back to the one before', () async {
      await twoDays();
      breakPages(file());
      final newest = backups().first.file.path;
      await Process.run('chmod', ['000', newest]);
      final storage = await launch();
      await Process.run('chmod', ['644', newest]);
      addTearDown(storage.database!.close);
      expect(await playlists(storage.database!), ['mon:1']);
      expect(
        (storage.notice! as DatabaseRestored).takenAt.toLocal(),
        DateTime(2026, 12, 28, 9),
      );
    });

    test('when the only backups cannot be read it does not start '
        'empty', () async {
      await dayWith('a');
      breakPages(file());
      final before = file().readAsBytesSync();
      final only = backups().single.file.path;
      await Process.run('chmod', ['000', only]);
      final storage = await launch();
      await Process.run('chmod', ['644', only]);
      expect(storage.notice, isA<DatabaseUnavailable>());
      expect(file().readAsBytesSync(), before);
      expect(asides(), isEmpty);
    });

    test('an oldest backup that cannot be deleted does not stop the '
        'new one', () async {
      await twoDays();
      final storage = await launch();
      addTearDown(storage.database!.close);
      final said = <String>[];
      final stuck = DatabaseBackups(folder(), keep: 2, warn: said.add);
      final oldest = backups().last.file.path;
      await Process.run('chflags', ['uchg', oldest]);
      await stuck.take(storage.database!.copyTo, now);
      await Process.run('chflags', ['nouchg', oldest]);
      expect(backups().map((b) => b.number), [3, 2, 1]);
      expect(said.single, startsWith('Could not delete fmp-000001-'));
    }, skip: Platform.isMacOS ? false : 'chflags is on macOS only');
  });

  test('an upgrade that keeps failing keeps the backups of other '
      'days', () async {
    final old = await SchemaVerifier(GeneratedHelper()).schemaAt(9);
    old.rawDatabase
      // 佔住升級要建的表的名字。
      ..execute('CREATE TABLE playlist_tracks (x)')
      ..execute('VACUUM INTO ?', [file().path]);
    old.close();
    folder().createSync();
    for (var day = 1; day <= 7; day++) {
      file().copySync(
        '${folder().path}/fmp-00000$day-2026120${day}T000000Z.sqlite',
      );
    }
    now = DateTime(2026, 12, 30, 9);
    for (var i = 0; i < 4; i++) {
      final storage = await launch();
      expect(storage.notice, isA<DatabaseUnavailable>());
    }
    expect(backups().map((b) => b.number).skip(1), [7, 6, 5, 4, 3, 2]);
    expect(versionOf(file()), 9);
  });

  group('broken copies', () {
    void copyFrom(String day) =>
        File('${file().path}.unreadable-${day}T000000Z').writeAsStringSync(day);

    test('a missing file costs none of the kept ones', () async {
      await dayWith('a');
      copyFrom('20261201');
      copyFrom('20261215');
      file().deleteSync();
      final storage = await launch();
      addTearDown(storage.database!.close);
      expect(asides(), hasLength(2));
    });

    test('the one just moved survives a power cut and a clock set '
        'back', () async {
      await dayWith('a');
      copyFrom('20261201');
      copyFrom('20261215');
      // 移開之後、還原之前斷電。
      breakPages(file());
      file().renameSync('${file().path}.unreadable-20200101T000000Z');
      final storage = await launch();
      addTearDown(storage.database!.close);
      expect(storage.notice, isA<DatabaseRestored>());
      expect(asides(), contains('fmp.sqlite.unreadable-20200101T000000Z'));
    });

    test('without backups, a power cut after moving the file still says so at '
        'the next start, once', () async {
      copyFrom('20261230');
      final storage = await launch();
      expect(storage.notice, isA<DatabaseReset>());
      await storage.database!.close();
      final again = await launch();
      addTearDown(again.database!.close);
      expect(again.notice, isNull);
      expect(asides(), hasLength(1));
    });

    for (final length in [1, 99, 511]) {
      test('a file cut to $length bytes is damaged', () async {
        await dayWith('a');
        final whole = file().readAsBytesSync();
        file().writeAsBytesSync(whole.sublist(0, length));
        final storage = await launch();
        expect(storage.notice, isA<DatabaseRestored>());
        expect(await playlists(storage.database!), ['a:1']);
        await storage.database!.close();
      });
    }
  });
}
