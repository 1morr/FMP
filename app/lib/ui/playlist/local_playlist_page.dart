import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/playlist/add_songs.dart';
import 'package:fmp/ui/playlist/edit_playlist.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/playlist/playlist_view.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:go_router/go_router.dart';

/// 使用者自己的一張歌單（決定 0172）：封面與顏色跟著第一首。開著的時候被刪掉就回到
/// 音樂庫。
class LocalPlaylistPage extends ConsumerWidget {
  const LocalPlaylistPage({super.key, required this.playlist, this.from});

  final LocalPlaylistRef playlist;
  final LocalOpenedFrom? from;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(playlistsProvider);
    final shown = all?.where((p) => p.ref == playlist).firstOrNull;
    if (shown == null) {
      // 蓋在別的頁底下時等輪到它再走，不把上面那一頁一起換掉。
      if (all != null && (ModalRoute.isCurrentOf(context) ?? true)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) context.go(Destination.library.path);
        });
      }
      return ColoredBox(color: context.fmpColors.bg);
    }
    final t = context.t;
    final tracks = ref.watch(playlistTracksProvider(playlist));
    final edits = PlaylistEdits.of(context);
    final first = tracks?.firstOrNull;
    return PlaylistView(
      id: playlist,
      sortKey: playlist.sortKey,
      heroTag: from?.coverTag ?? PlaylistCoverTag(playlist),
      title: shown.name,
      // 拖動時先看讀到的第一首，封面不等資料庫寫完才換。
      coverUrl: tracks == null
          ? shown.coverLargeUrl ?? shown.coverUrl
          : first?.largestCoverUrl,
      coverPreviewUrl: tracks == null ? shown.coverUrl : first?.coverUrl,
      count: (tracks?.length ?? shown.trackCount) == 0
          ? null
          : t.playlist.count(n: tracks?.length ?? shown.trackCount),
      tracks: tracks ?? const [],
      loading: tracks == null && shown.trackCount > 0,
      onPlay: () => playOrPauseLocal(ref, playlist),
      onShuffle: () => playLocal(ref, playlist, shuffle: true),
      own: OwnPlaylist(
        renaming: from?.rename ?? false,
        onRename: (name) => unawaited(edits.rename(shown, name)),
        onAdd: () => unawaited(showAddSongs(context, playlist)),
        onRemove: (tracks) => unawaited(edits.remove(playlist, tracks)),
        onMove: (track, after) =>
            unawaited(edits.moveTracks(playlist, [track], after)),
        onDelete: () => unawaited(edits.delete(context, shown)),
        empty: (context, padding) => _suggestions(context, ref, padding),
      ),
    );
  }

  /// 還沒有歌：直接列最近聽的（或今日熱門），按「＋」就加進來。
  List<Widget> _suggestions(
    BuildContext context,
    WidgetRef ref,
    EdgeInsets padding,
  ) {
    final touch = FormFactor.of(context).density == Density.touch;
    final (:title, :tracks) = suggestedSongs(context, ref);
    final List<Track> few = tracks.take(10).toList();
    if (few.isEmpty) return const [];
    return [
      SliverPadding(
        padding: padding.copyWith(top: FmpSpace.s3, bottom: FmpSpace.s1),
        sliver: SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(left: FmpSpace.s2),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: touch ? 20 : 15,
                  height: touch ? 25 / 20 : 20 / 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0,
                  color: context.fmpColors.label,
                ),
              ),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: padding,
        sliver: SliverFixedExtentList.builder(
          itemExtent: touch ? TrackRow.touchHeight : TrackRow.height66,
          itemCount: few.length,
          itemBuilder: (context, i) => AddSongRow(
            key: ValueKey(few[i].ref),
            playlist: playlist,
            track: few[i],
          ),
        ),
      ),
    ];
  }
}
