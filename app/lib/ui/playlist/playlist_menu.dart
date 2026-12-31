import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/playlist/edit_playlist.dart';

enum _Choice { play, shuffle, rename, delete }

/// 音樂庫與側欄上一張歌單的選單；[onRename] 就地改名。
Future<void> showPlaylistMenu(
  BuildContext context,
  WidgetRef ref,
  LocalPlaylist playlist, {
  required Offset at,
  required VoidCallback onRename,
}) async {
  final t = context.t;
  final edits = PlaylistEdits.of(context);
  final chosen = await showGlassMenu<_Choice>(
    context: context,
    at: at,
    entries: [
      if (playlist.trackCount > 0) ...[
        GlassMenuItem(
          value: _Choice.play,
          label: t.nowPlaying.play,
          icon: FmpIcons.play,
        ),
        GlassMenuItem(
          value: _Choice.shuffle,
          label: t.playlist.shuffle,
          icon: FmpIcons.shuffle,
        ),
      ],
      GlassMenuItem(
        value: _Choice.rename,
        label: t.shell.library.rename,
        icon: FmpIcons.pencil,
      ),
      const GlassMenuDivider(),
      GlassMenuItem(
        value: _Choice.delete,
        label: t.shell.library.delete,
        icon: FmpIcons.trash,
        destructive: true,
      ),
    ],
  );
  if (chosen == null || !context.mounted) return;
  switch (chosen) {
    case _Choice.play:
      playLocal(ref, playlist.ref);
    case _Choice.shuffle:
      playLocal(ref, playlist.ref, shuffle: true);
    case _Choice.rename:
      onRename();
    case _Choice.delete:
      unawaited(edits.delete(context, playlist));
  }
}
