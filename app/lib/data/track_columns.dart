import 'package:drift/drift.dart';
import 'package:fmp/domain/track.dart';

/// 存一首曲目的欄位，要整首存下來的表共用（播放紀錄；之後的歌單）。曲目 id
/// 存在這裡，改插件的 id 格式時要寫資料 migration（brief〈插件〉）。
mixin TrackColumns on Table {
  TextColumn get pluginId => text()();
  TextColumn get trackId => text()();
  TextColumn get title => text()();
  TextColumn get author => text()();
  IntColumn get durationMs => integer().nullable()();
  TextColumn get coverUrl => text().nullable()();
  TextColumn get coverLargeUrl => text().nullable()();
  IntColumn get playCount => integer().nullable()();
  IntColumn get partCount => integer().nullable()();
  TextColumn get url => text().nullable()();
}

/// [track] 在 [TrackColumns] 的值，欄位名對值；和表自己的欄位合起來寫入。
Map<String, Expression> trackColumnValues(Track track) => {
  'plugin_id': Variable(track.ref.pluginId),
  'track_id': Variable(track.ref.trackId),
  'title': Variable(track.title),
  'author': Variable(track.author),
  'duration_ms': Variable(track.duration?.inMilliseconds),
  'cover_url': Variable(track.coverUrl),
  'cover_large_url': Variable(track.coverLargeUrl),
  'play_count': Variable(track.playCount),
  'part_count': Variable(track.partCount),
  'url': Variable(track.url),
};

/// 從有 [TrackColumns] 的一列讀回曲目。
Track trackFromColumns(QueryRow row) => Track(
  ref: TrackRef(
    pluginId: row.read<String>('plugin_id'),
    trackId: row.read<String>('track_id'),
  ),
  title: row.read<String>('title'),
  author: row.read<String>('author'),
  duration: switch (row.readNullable<int>('duration_ms')) {
    final ms? => Duration(milliseconds: ms),
    null => null,
  },
  coverUrl: row.readNullable<String>('cover_url'),
  coverLargeUrl: row.readNullable<String>('cover_large_url'),
  playCount: row.readNullable<int>('play_count'),
  partCount: row.readNullable<int>('part_count'),
  url: row.readNullable<String>('url'),
);
