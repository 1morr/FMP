import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:go_router/go_router.dart';

/// 推薦歌單的「看全部」。
const recommendedPath = '/recommended';

/// 音源上的一張歌單。
const remotePlaylistPath = '/playlist/:source/:id';

/// 使用者自己的一張歌單。
const localPlaylistPath = '/my/:id';

String _localPath(LocalPlaylistRef playlist) => '/my/${playlist.id}';

/// 路徑是哪一張自己的歌單；不是就 null。
LocalPlaylistRef? localPlaylistAt(String path) {
  final id = int.tryParse(
    path.startsWith('/my/') ? path.substring('/my/'.length) : '',
  );
  return id == null ? null : LocalPlaylistRef(id);
}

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

/// 打開自己的歌單。正開著另一張自己的歌單時換掉它，不一層一層疊；就是這一張時
/// 不動。播放頁蓋著時先收起來（提示上的「打開」）。[rename] 是打開就改名。
void openLocalPlaylist(
  BuildContext context,
  LocalPlaylistRef playlist, {
  Object? coverTag,
  bool rename = false,
}) {
  final router = GoRouter.of(context);
  String top() =>
      router.routerDelegate.currentConfiguration.last.matchedLocation;
  if (top() == '/player' && router.canPop()) router.pop();
  final path = _localPath(playlist);
  final extra = LocalOpenedFrom(coverTag: coverTag, rename: rename);
  final now = localPlaylistAt(top());
  if (now == playlist && !rename) return;
  unawaited(
    now == null
        ? router.push(path, extra: extra)
        : router.pushReplacement(path, extra: extra),
  );
}

/// 自己的歌單是從哪裡打開的：封面從哪個標籤移過去，與要不要馬上改名。
@immutable
class LocalOpenedFrom {
  const LocalOpenedFrom({this.coverTag, this.rename = false});

  final Object? coverTag;
  final bool rename;
}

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
