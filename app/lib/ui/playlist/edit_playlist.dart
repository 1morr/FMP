import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/ui/common/confirm_dialog.dart';
import 'package:fmp/ui/playlist/play_playlist.dart';
import 'package:fmp/ui/toast/toast.dart';

/// 改自己的歌單，與改完的提示（決定 0172）。加歌、移除、改名可以復原，刪除先問一次。
/// 存不進去時一律提示，畫面回到原本的樣子（[Playlists]）。
///
/// 拿的是容器：選單與畫面可能在寫進去之前就收掉了。
class PlaylistEdits {
  PlaylistEdits(this._container);

  factory PlaylistEdits.of(BuildContext context) =>
      PlaylistEdits(ProviderScope.containerOf(context, listen: false));

  final ProviderContainer _container;

  Playlists get _playlists => _container.read(playlistsProvider.notifier);

  String _nameOf(LocalPlaylistRef playlist) =>
      shortName(_playlists.find(playlist)?.name ?? '');

  /// 做 [work]；存不進去、歌單已經不在時提示，回 null。
  Future<T?> _try<T extends Object>(Future<T> Function() work) async {
    try {
      return await work();
    } on PlaylistGone {
      _say(t.playlist.gone, icon: FmpIcons.warn);
    } on Object {
      // [Playlists] 記過 log 了。
      _say(t.playlist.saveFailed, icon: FmpIcons.warn);
    }
    return null;
  }

  Future<bool> _done(Future<void> Function() work) async =>
      await _try(() async {
        await work();
        return true;
      }) ??
      false;

  void _say(String text, {FmpIcons? icon, ToastAction? action}) => _container
      .read(toastProvider.notifier)
      .show(ToastMessage(text, icon: icon, action: action));

  ToastAction _undo(Future<void> Function() work) =>
      ToastAction(t.playlist.undo, () => unawaited(_done(work)));

  /// 建一張；[name] 是空的時候叫「新歌單」。
  Future<LocalPlaylistRef?> create(String name) => _try(
    () => _playlists.create(name.isEmpty ? t.shell.library.defaultName : name),
  );

  /// 空的、沒有變的不算改。
  Future<void> rename(LocalPlaylist playlist, String? name) async {
    if (name == null || name.isEmpty || name == playlist.name) return;
    if (!await _done(() => _playlists.rename(playlist.ref, name))) return;
    _say(
      t.playlist.renamed,
      action: _undo(() => _playlists.rename(playlist.ref, playlist.name)),
    );
  }

  /// 問過才刪；回傳刪了沒有。
  Future<bool> delete(BuildContext context, LocalPlaylist playlist) async {
    final confirm = t.playlist.deleteConfirm;
    final yes = await showConfirmDialog(
      context,
      title: confirm.title(name: shortName(playlist.name)),
      message: playlist.trackCount == 0
          ? confirm.messageEmpty
          : confirm.message(count: playlist.trackCount),
      cancelLabel: confirm.cancel,
      confirmLabel: confirm.confirm,
      destructive: true,
    );
    if (!yes || !await _done(() => _playlists.delete(playlist.ref))) {
      return false;
    }
    _say(t.playlist.deleted(name: shortName(playlist.name)));
    return true;
  }

  /// 加進去並說加了幾首；都已經在裡面時只說在裡面。[open] 是新建的那張，提示上放
  /// 「打開」。
  Future<bool> add(
    LocalPlaylistRef playlist,
    List<Track> tracks, {
    void Function()? open,
  }) async {
    final result = await _try(() => _playlists.add(playlist, tracks));
    if (result == null) return false;
    final to = t.playlist.addTo;
    final name = _nameOf(playlist);
    final added = result.added.length;
    if (added == 0) {
      _say(
        tracks.length == 1
            ? to.alreadyThere(name: name)
            : to.allThere(count: tracks.length, name: name),
      );
      return true;
    }
    _say(
      tracks.length == 1
          ? to.added(name: name)
          : result.alreadyThere == 0
          ? to.addedCount(count: added, name: name)
          : to.addedSome(count: added, name: name, there: result.alreadyThere),
      icon: FmpIcons.check,
      action: open != null
          ? ToastAction(to.open, open)
          : _undo(() => _playlists.remove(playlist, result.added)),
    );
    return true;
  }

  Future<void> remove(LocalPlaylistRef playlist, List<Track> tracks) async {
    if (tracks.isEmpty) return;
    final removed = await _try(
      () => _playlists.remove(playlist, [for (final t in tracks) t.ref]),
    );
    if (removed == null || removed.length == 0) return;
    _say(
      tracks.length == 1
          ? t.playlist.removed(title: shortName(tracks.single.title))
          : t.playlist.removedCount(count: removed.length),
      action: _undo(() => _playlists.putBack(removed)),
    );
  }

  /// 加歌的面板用：不提示，只在存不進去時說。
  Future<void> put(
    LocalPlaylistRef playlist,
    List<Track> tracks, {
    required bool inside,
  }) => _done(
    () => inside
        ? _playlists.add(playlist, tracks)
        : _playlists.remove(playlist, [for (final t in tracks) t.ref]),
  );

  Future<void> move(LocalPlaylistRef playlist, LocalPlaylistRef? after) =>
      _done(() => _playlists.move(playlist, after: after));

  Future<void> moveTracks(
    LocalPlaylistRef playlist,
    List<TrackRef> tracks,
    TrackRef? after,
  ) => _done(() => _playlists.moveTracks(playlist, tracks, after: after));
}

/// 提示與確認框裡的名稱：太長的剪到 16 個字。
String shortName(String name) {
  final characters = name.characters;
  return characters.length > 16 ? '${characters.take(15)}…' : name;
}

/// 播整張；正在播的就是它時是暫停或繼續。沒有歌時提示。
void playOrPauseLocal(WidgetRef ref, LocalPlaylistRef playlist) =>
    playOrPauseSource(ref, playlist, () => playLocal(ref, playlist));

void playLocal(
  WidgetRef ref,
  LocalPlaylistRef playlist, {
  bool shuffle = false,
}) {
  final playlists = ref.read(playlistsProvider.notifier);
  final toasts = ref.read(toastProvider.notifier);
  unawaited(
    playlists.play(playlist, shuffle: shuffle).then((played) {
      if (!played) toasts.show(ToastMessage(t.playlist.empty));
    }),
  );
}
