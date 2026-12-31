import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:fmp/ui/common/expanding_rows.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/playlist/play_playlist.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';

/// 首頁的「推薦歌單」一排（決定 0170）：各音源輪流一張，標題點進去看全部。什麼都
/// 沒有時整排不出現。自己讀資料，整塊可以搬；[insets] 是內容離頁面兩側多遠，
/// [padding] 是出現時跟著讓出來的上下距離。
class RecommendedSection extends ConsumerWidget {
  const RecommendedSection({
    super.key,
    required this.insets,
    this.padding = EdgeInsets.zero,
    this.source,
  });

  final EdgeInsets insets;
  final EdgeInsets padding;

  /// 只看哪個音源的，null 是全部。
  final String? source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref
        .watch(recommendationsProvider)
        .only(source)
        .interleaved;
    return ExpandingRows(
      expanded: playlists.isNotEmpty,
      child: Padding(
        padding: padding,
        child: PreservedSwitcher(
          child: CoverShelf(
            key: ValueKey(source),
            title: context.t.playlist.recommended,
            insets: insets,
            count: playlists.length,
            onTitle: () => openRecommended(context),
            itemBuilder: (context, i, size) =>
                PlaylistCard(playlist: playlists[i], size: size),
          ),
        ),
      ),
    );
  }
}

/// 一張推薦歌單。
class PlaylistCard extends ConsumerWidget {
  const PlaylistCard({super.key, required this.playlist, required this.size});

  final RemotePlaylist playlist;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) => CoverCard.playlist(
    key: ValueKey(playlist.ref),
    size: size,
    coverUrl: playlist.coverLargeUrl ?? playlist.coverUrl,
    title: playlist.title,
    // YouTube 的推薦沒有首數，寫是誰的。
    detail: switch (playlist.trackCount) {
      final count? => context.t.playlist.count(n: count),
      null => playlist.author ?? '',
    },
    pluginId: playlist.ref.pluginId,
    source: playlist.ref,
    heroTag: PlaylistCoverTag(playlist.ref),
    onOpen: () => openRemotePlaylist(context, playlist.ref),
    onPlay: () => playOrPausePlaylist(ref, playlist),
  );
}
