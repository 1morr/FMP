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

/// 存著的選填數字；不是整數或小於 [min] 時當成不知道。選填欄位壞掉不能讓整首歌
/// （連同整個佇列、整組臨時播放）讀不回來，所以不強制轉型。
int? optionalInt(Object? stored, {int min = 0}) =>
    stored is int && stored >= min ? stored : null;

/// 存著的選填文字；不是字串或是空的時當成不知道（同 [optionalInt]）。
String? optionalText(Object? stored) =>
    stored is String && stored.isNotEmpty ? stored : null;

/// 從有 [TrackColumns] 的一列讀回曲目；選填的壞了當成不知道。
Track trackFromColumns(QueryRow row, {TrackAccess? access}) => Track(
  ref: TrackRef(
    pluginId: row.read<String>('plugin_id'),
    trackId: row.read<String>('track_id'),
  ),
  title: row.read<String>('title'),
  author: row.read<String>('author'),
  duration: switch (optionalInt(row.data['duration_ms'])) {
    final ms? => Duration(milliseconds: ms),
    null => null,
  },
  coverUrl: optionalText(row.data['cover_url']),
  coverLargeUrl: optionalText(row.data['cover_large_url']),
  playCount: optionalInt(row.data['play_count']),
  partCount: optionalInt(row.data['part_count'], min: 1),
  url: optionalText(row.data['url']),
  access: access,
);
