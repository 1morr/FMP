import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:go_router/go_router.dart';

/// 推薦歌單的「看全部」。
const recommendedPath = '/recommended';

/// 音源上的一張歌單。
const remotePlaylistPath = '/playlist/:source/:id';

void openRecommended(BuildContext context) =>
    unawaited(context.push(recommendedPath));

/// 整張榜，與「今日熱門」。
const chartPath = '/chart/:source/:id';
const todayHotPath = '/today';

/// 從哪裡打開的，給打開的那一頁：封面從哪個標籤移過去（同一份在首頁可以出現兩次），
/// 還沒讀到時先畫的名稱與封面。
typedef OpenedFrom = ({Object? coverTag, RemotePlaylist? playlist});

/// [known] 是手上已經有的名稱與封面，[coverTag] 是封面現在的標籤，沒給是卡片上的
/// 那個（[PlaylistCoverTag]）。
void openRemotePlaylist(
  BuildContext context,
  RemotePlaylistRef playlist, {
  RemotePlaylist? known,
  Object? coverTag,
}) => unawaited(
  context.push(
    '/playlist/${Uri.encodeComponent(playlist.pluginId)}'
    '/${Uri.encodeComponent(playlist.playlistId)}',
    extra: (coverTag: coverTag, playlist: known),
  ),
);

/// 打開整張榜；[coverTag] 同 [openRemotePlaylist]。
void openChart(BuildContext context, ChartRef chart, {Object? coverTag}) =>
    unawaited(
      context.push(
        '/chart/${Uri.encodeComponent(chart.pluginId)}'
        '/${Uri.encodeComponent(chart.chartId)}',
        extra: (coverTag: coverTag, playlist: null),
      ),
    );

void openTodayHot(BuildContext context) =>
    unawaited(context.push(todayHotPath));

/// 首頁捷徑上的封面移到標頭時認的標籤；同一份也可能在下面的卡片上。
@immutable
class ShortcutCoverTag {
  const ShortcutCoverTag(this.list);

  final Object list;

  @override
  bool operator ==(Object other) =>
      other is ShortcutCoverTag && other.list == list;

  @override
  int get hashCode => Object.hash(ShortcutCoverTag, list);
}

/// 歌單或榜的封面在卡片與標頭之間移動時認的標籤。
@immutable
class PlaylistCoverTag {
  const PlaylistCoverTag(this.playlist);

  final Object playlist;

  @override
  bool operator ==(Object other) =>
      other is PlaylistCoverTag && other.playlist == playlist;

  @override
  int get hashCode => Object.hash(PlaylistCoverTag, playlist);
}
