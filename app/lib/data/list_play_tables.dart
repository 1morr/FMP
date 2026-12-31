import 'package:drift/drift.dart';

/// 每張歌單、榜被整份播過幾次，首頁的捷徑照它排（決定 0170）。一份一列。
@DataClassName('ListPlayRow')
class ListPlays extends Table {
  /// 是哪一種：`chart`、`playlist`（音源上的歌單）或 `local`（自己的歌單，[pluginId]
  /// 是空字串）。
  TextColumn get kind => text()();
  TextColumn get pluginId => text()();

  /// 榜或歌單在那個插件裡的 id。
  TextColumn get listId => text()();

  /// 最後一次播時的名稱與封面：不在推薦裡了也畫得出來。
  TextColumn get title => text()();
  TextColumn get coverUrl => text().nullable()();
  TextColumn get coverLargeUrl => text().nullable()();

  IntColumn get plays => integer()();

  /// 最後一次播的時間（unix 毫秒）。
  IntColumn get lastPlayedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {kind, pluginId, listId};
}
