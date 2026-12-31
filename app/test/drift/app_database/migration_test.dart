import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/data/database.dart';

import 'generated/schema.dart';
import 'generated/schema_v1.dart' as v1;
import 'generated/schema_v2.dart' as v2;
import 'generated/schema_v3.dart' as v3;
import 'generated/schema_v4.dart' as v4;
import 'generated/schema_v6.dart' as v6;
import 'generated/schema_v7.dart' as v7;
import 'generated/schema_v8.dart' as v8;
import 'generated/schema_v9.dart' as v9;
import 'generated/schema_v10.dart' as v10;

/// 升級測試。改 schema 的流程照 architecture〈測試策略〉；`generated/` 是
/// `dart run drift_dev make-migrations` 依 `drift_schemas/` 的快照產生的
/// 各版本資料庫，不要手改。`make-migrations` 不會覆寫本檔。
///
/// 下面的「simple migrations」自動涵蓋每一對版本，加版本時不用改。某一步
/// 會改到既有欄位（型別、約束、搬資料，例如改插件的曲目 id 格式）時，照
/// https://drift.simonbinder.eu/migrations/tests/#verifying-data-integrity
/// 在本檔最後的 `data integrity` 加一條 `verifier.testWithDataIntegrity`：
/// 在舊版本放幾列資料，升級後逐欄比對。
void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('the schema version matches the latest snapshot', () {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    // 版本加了卻沒跑 make-migrations，這裡就紅。
    expect(db.schemaVersion, GeneratedHelper.versions.last);
  });

  test('a new database matches the latest snapshot', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await verifier.migrateAndValidate(db, db.schemaVersion);
  });

  group('simple migrations', () {
    // 從每個舊版本的空資料庫升到每個較新的版本，驗證 schema 跟快照一致。
    const versions = GeneratedHelper.versions;
    for (final (i, fromVersion) in versions.indexed) {
      for (final toVersion in versions.skip(i + 1)) {
        test('from $fromVersion to $toVersion', () async {
          final schema = await verifier.schemaAt(fromVersion);
          final db = AppDatabase(schema.newConnection());
          addTearDown(db.close);

          await verifier.migrateAndValidate(db, toVersion);
        });
      }
    }
  });

  group('data integrity', () {
    // v1 沒有表：升級後佇列的兩張表是空的，App 從空佇列開始。
    test('from 1 to 2', () async {
      await verifier.testWithDataIntegrity(
        oldVersion: 1,
        newVersion: 2,
        createOld: v1.DatabaseAtV1.new,
        createNew: v2.DatabaseAtV2.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) {},
        validateItems: (newDb) async {
          expect(await newDb.select(newDb.queueEntries).get(), isEmpty);
          expect(await newDb.select(newDb.queueStates).get(), isEmpty);
        },
      );
    });

    // v4 的 queue_entries 多一欄大封面：舊的列照舊讀得到，大封面是 null。
    test('from 3 to 4', () async {
      await verifier.testWithDataIntegrity(
        oldVersion: 3,
        newVersion: 4,
        createOld: v3.DatabaseAtV3.new,
        createNew: v4.DatabaseAtV4.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) {
          batch.insert(
            oldDb.queueEntries,
            const v3.QueueEntriesData(
              entryId: 1,
              playOrder: 0,
              pluginId: 'songs',
              trackId: 'a',
              title: 'Title a',
              author: 'Author a',
              coverUrl: 'https://img.example.com/a.webp',
            ),
          );
        },
        validateItems: (newDb) async {
          final row = await newDb.select(newDb.queueEntries).getSingle();
          expect(row.trackId, 'a');
          expect(row.coverUrl, 'https://img.example.com/a.webp');
          expect(row.coverLargeUrl, isNull);
        },
      );
    });

    // v7 多了播放紀錄，queue_entries 多三欄：舊的列照舊，新的三欄是 null。
    test('from 6 to 7', () async {
      const entry = v6.QueueEntriesData(
        entryId: 3,
        playOrder: 0,
        originalOrder: 2,
        pluginId: 'songs',
        trackId: 'a',
        title: 'Title a',
        author: 'Author a',
        durationMs: 1000,
        coverUrl: 'https://img.example.com/a.webp',
      );
      const state = v6.QueueStatesData(
        id: 0,
        currentEntryId: 3,
        nextEntryId: 4,
        shuffled: 1,
        repeat: 'all',
        positionMs: 42000,
      );
      const search = v6.SearchHistoryEntriesData(query: 'q', searchedAt: 7);
      const setting = v6.SettingEntriesData(key: 'k', value: 'v');
      await verifier.testWithDataIntegrity(
        oldVersion: 6,
        newVersion: 7,
        createOld: v6.DatabaseAtV6.new,
        createNew: v7.DatabaseAtV7.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) => batch
          ..insert(oldDb.queueEntries, entry)
          ..insert(oldDb.queueStates, state)
          ..insert(oldDb.searchHistoryEntries, search)
          ..insert(oldDb.settingEntries, setting),
        validateItems: (newDb) async {
          final row = await newDb.select(newDb.queueEntries).getSingle();
          expect(row.toJson(), {
            ...entry.toJson(),
            'playCount': null,
            'partCount': null,
            'url': null,
          });
          expect(
            (await newDb.select(newDb.queueStates).getSingle()).toJson(),
            state.toJson(),
          );
          expect(
            (await newDb.select(newDb.searchHistoryEntries).getSingle())
                .toJson(),
            search.toJson(),
          );
          expect(
            (await newDb.select(newDb.settingEntries).getSingle()).toJson(),
            setting.toJson(),
          );
          expect(await newDb.select(newDb.playHistoryEntries).get(), isEmpty);
        },
      );
    });

    // v8 多了遠端歌單的快取：其他的照舊，新的四張表是空的。
    test('from 7 to 8', () async {
      const queued = v7.QueueEntriesData(
        entryId: 3,
        playOrder: 0,
        pluginId: 'songs',
        trackId: 'a',
        title: 'Title a',
        author: 'Author a',
        playCount: 5,
      );
      const played = v7.PlayHistoryEntriesData(
        id: 1,
        pluginId: 'songs',
        trackId: 'a',
        title: 'Title a',
        author: 'Author a',
        playedAt: 9,
      );
      const setting = v7.SettingEntriesData(key: 'k', value: 'v');
      await verifier.testWithDataIntegrity(
        oldVersion: 7,
        newVersion: 8,
        createOld: v7.DatabaseAtV7.new,
        createNew: v8.DatabaseAtV8.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) => batch
          ..insert(oldDb.queueEntries, queued)
          ..insert(oldDb.playHistoryEntries, played)
          ..insert(oldDb.settingEntries, setting),
        validateItems: (newDb) async {
          expect(
            (await newDb.select(newDb.queueEntries).getSingle()).toJson(),
            queued.toJson(),
          );
          expect(
            (await newDb.select(newDb.playHistoryEntries).getSingle()).toJson(),
            played.toJson(),
          );
          expect(
            (await newDb.select(newDb.settingEntries).getSingle()).toJson(),
            setting.toJson(),
          );
          expect(
            await newDb.select(newDb.recommendationSnapshots).get(),
            isEmpty,
          );
          expect(
            await newDb.select(newDb.recommendationEntries).get(),
            isEmpty,
          );
          expect(await newDb.select(newDb.cachedPlaylists).get(), isEmpty);
          expect(await newDb.select(newDb.cachedPlaylistTracks).get(), isEmpty);
        },
      );
    });

    // v9 一個音源可以有好幾張榜：舊的榜變成那個音源的第一張，其他的照舊。
    test('from 8 to 9', () async {
      const charts = {
        'bilibili': 'music',
        'netease': 'hot',
        'youtube': 'videos',
        'other': '',
      };
      v8.ChartEntriesData entry(String plugin, int rank) => v8.ChartEntriesData(
        pluginId: plugin,
        rank: rank,
        trackId: 't$rank',
        title: 'Title $rank',
        author: 'Author',
        durationMs: 1000,
        coverUrl: 'https://img.example.com/$rank.webp',
        coverLargeUrl: 'https://img.example.com/$rank-large.webp',
        playCount: 5,
        partCount: 2,
        url: 'https://example.com/$rank',
      );
      const queued = v8.QueueEntriesData(
        entryId: 3,
        playOrder: 0,
        pluginId: 'songs',
        trackId: 'a',
        title: 'Title a',
        author: 'Author a',
      );
      const played = v8.PlayHistoryEntriesData(
        id: 1,
        pluginId: 'songs',
        trackId: 'a',
        title: 'Title a',
        author: 'Author a',
        playedAt: 9,
      );
      const setting = v8.SettingEntriesData(key: 'k', value: 'v');
      const cached = v8.CachedPlaylistTracksData(
        pluginId: 'songs',
        trackId: 'a',
        title: 'Title a',
        author: 'Author a',
        playlistId: 'p',
        access: 'membership',
        position: 0,
      );
      await verifier.testWithDataIntegrity(
        oldVersion: 8,
        newVersion: 9,
        createOld: v8.DatabaseAtV8.new,
        createNew: v9.DatabaseAtV9.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) {
          for (final (i, plugin) in charts.keys.indexed) {
            batch
              ..insert(
                oldDb.chartSnapshots,
                v8.ChartSnapshotsData(pluginId: plugin, fetchedAt: i),
              )
              ..insert(oldDb.chartEntries, entry(plugin, 0))
              ..insert(oldDb.chartEntries, entry(plugin, 1));
          }
          batch
            ..insert(oldDb.queueEntries, queued)
            ..insert(oldDb.playHistoryEntries, played)
            ..insert(oldDb.settingEntries, setting)
            ..insert(oldDb.cachedPlaylistTracks, cached);
        },
        validateItems: (newDb) async {
          final snapshots = await newDb.select(newDb.chartSnapshots).get();
          expect(
            [for (final s in snapshots) s.toJson()],
            unorderedEquals([
              for (final (i, MapEntry(:key, :value)) in charts.entries.indexed)
                {'pluginId': key, 'chartId': value, 'fetchedAt': i},
            ]),
          );
          final entries = await newDb.select(newDb.chartEntries).get();
          expect(
            [for (final e in entries) e.toJson()],
            unorderedEquals([
              for (final MapEntry(:key, :value) in charts.entries)
                for (final rank in [0, 1])
                  {
                    ...entry(key, rank).toJson(),
                    'chartId': value,
                    'access': null,
                  },
            ]),
          );
          expect(await newDb.select(newDb.listPlays).get(), isEmpty);
          expect(
            (await newDb.select(newDb.queueEntries).getSingle()).toJson(),
            queued.toJson(),
          );
          expect(
            (await newDb.select(newDb.playHistoryEntries).getSingle()).toJson(),
            played.toJson(),
          );
          expect(
            (await newDb.select(newDb.settingEntries).getSingle()).toJson(),
            setting.toJson(),
          );
          expect(
            (await newDb.select(newDb.cachedPlaylistTracks).getSingle())
                .toJson(),
            cached.toJson(),
          );
        },
      );
    });

    // v10 多了使用者的歌單：其他每一張表的列都照舊，新的兩張是空的。
    test('from 9 to 10', () async {
      Future<Map<String, List<Map<String, Object?>>>> everything(
        GeneratedDatabase db,
        Iterable<String> tables,
      ) async => {
        for (final table in tables)
          table: [
            for (final row
                in await db.customSelect('SELECT * FROM $table').get())
              row.data,
          ],
      };
      final schema = await verifier.schemaAt(9);
      final old = v9.DatabaseAtV9(schema.newConnection());
      final tables = [for (final t in old.allTables) t.actualTableName];
      for (final table in old.allTables) {
        // 每一欄都放一個認得出來的值。
        final columns = table.$columns;
        for (final n in [0, 1]) {
          await old.customStatement(
            'INSERT INTO ${table.actualTableName} '
            '(${columns.map((c) => c.name).join(', ')}) VALUES '
            '(${columns.map((c) => c.type == DriftSqlType.int ? n : "'${c.name} $n'").join(', ')})',
          );
        }
      }
      final before = await everything(old, tables);
      expect(before, hasLength(12));
      await old.close();

      final db = AppDatabase(schema.newConnection());
      await verifier.migrateAndValidate(db, 10);
      await db.close();

      final now = v10.DatabaseAtV10(schema.newConnection());
      addTearDown(now.close);
      expect(await everything(now, tables), before);
      expect(await now.select(now.playlists).get(), isEmpty);
      expect(await now.select(now.playlistTracks).get(), isEmpty);
    });
  });
}
