import 'dart:async';

import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart' show describeDatabaseError;
import 'package:fmp/data/playlist_store.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/library/playlist_sort.dart';
import 'package:fmp/playback/queue_controller.dart';

export 'package:fmp/data/playlist_store.dart' show PlaylistGone, RemovedTracks;

/// 現在幾點；記歌單什麼時候建的、加的。測試換成假的時鐘。
final playlistsClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// 啟動時讀回的歌單，`main` 在 `runApp` 前讀好再 override 進來：第一個畫面側欄就有。
/// null 是還沒讀。
final savedPlaylistsProvider = Provider<List<LocalPlaylist>?>((ref) => null);

/// 使用者的歌單，照自己排的順序；還沒讀回來是 null。
final playlistsProvider = NotifierProvider<Playlists, List<LocalPlaylist>?>(
  Playlists.new,
);

/// 一張歌單的曲目，照歌單的順序；還沒讀到是 null。
final playlistTracksProvider = NotifierProvider.autoDispose
    .family<PlaylistTracks, List<Track>?, LocalPlaylistRef>(PlaylistTracks.new);

/// 歌單的名稱：連續的空白併成一個，最長 80 個字；什麼都沒打是空字串。
String playlistNameOf(String typed) => typed
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .characters
    .take(playlistNameLength)
    .toString()
    .trim();

const playlistNameLength = 80;

/// 歌單的每個動作都經過這裡：先寫進資料庫，再把受影響的重讀一次。寫不進去時畫面回到
/// 資料庫裡的樣子，例外丟給呼叫的人，由畫面提示。
///
/// 拖動先改畫面再寫，放開的那一格才不會跳回去。
class Playlists extends Notifier<List<LocalPlaylist>?> {
  /// 正開著的歌單。
  final _open = <LocalPlaylistRef, PlaylistTracks>{};

  /// 曲目改過、還沒重讀的。
  final _stale = <LocalPlaylistRef>{};

  /// 每個動作加一：讀到一半又有新的動作，讀到的就不算，由最後那次讀。
  int _changes = 0;

  PlaylistStore get _store => ref.read(playlistStoreProvider);
  DateTime get _now => ref.read(playlistsClockProvider)();

  @override
  List<LocalPlaylist>? build() {
    ref.watch(playlistStoreProvider);
    final saved = ref.read(savedPlaylistsProvider);
    if (saved == null) unawaited(_read().catchError(_unreadable));
    return saved;
  }

  LocalPlaylist? find(LocalPlaylistRef playlist) =>
      state?.where((p) => p.ref == playlist).firstOrNull;

  /// 已經有 [tracks] 每一首的歌單。
  Future<Set<LocalPlaylistRef>> containing(Iterable<TrackRef> tracks) =>
      _store.containing(tracks);

  /// 所有歌單裡的歌，同一首只算一次；沒有網路時「加歌」從這裡找。
  Future<List<Track>> everySong() async {
    final songs = <TrackRef, Track>{};
    for (final playlist in state ?? const <LocalPlaylist>[]) {
      for (final track in await _store.tracks(playlist.ref)) {
        songs.putIfAbsent(track.ref, () => track);
      }
    }
    return songs.values.toList();
  }

  /// 建一張空的，排在最前面。
  Future<LocalPlaylistRef> create(String name) =>
      _change((store) => store.create(name, _now));

  Future<void> rename(LocalPlaylistRef playlist, String name) =>
      _change((store) => store.rename(playlist, name));

  Future<void> delete(LocalPlaylistRef playlist) async {
    await _change((store) => store.delete(playlist));
    ref.read(listPlaysProvider.notifier).forget(playlist);
    unawaited(
      ref
          .read(playlistSortsProvider.notifier)
          .choose(playlist.sortKey, PlaylistSort.own),
    );
  }

  /// 移到 [after] 的後面；null 是移到最前面。
  Future<void> move(LocalPlaylistRef playlist, {LocalPlaylistRef? after}) {
    if (state case final all?) {
      final moved = all.where((p) => p.ref == playlist);
      final rest = [
        for (final p in all)
          if (p.ref != playlist) p,
      ];
      final at = after == null ? 0 : rest.indexWhere((p) => p.ref == after) + 1;
      state = rest..insertAll(at, moved);
    }
    return _change((store) => store.move(playlist, after: after));
  }

  Future<AddedTracks> add(LocalPlaylistRef playlist, List<Track> tracks) =>
      _change((store) => store.add(playlist, tracks, _now), songsOf: playlist);

  Future<RemovedTracks> remove(
    LocalPlaylistRef playlist,
    Iterable<TrackRef> tracks,
  ) {
    final going = tracks.toSet();
    _open[playlist]?._edit(
      (all) => [
        for (final track in all)
          if (!going.contains(track.ref)) track,
      ],
    );
    return _change((store) => store.remove(playlist, going), songsOf: playlist);
  }

  /// 復原 [remove]。
  Future<void> putBack(RemovedTracks removed) =>
      _change((store) => store.putBack(removed), songsOf: removed.playlist);

  /// 把 [tracks] 依序移到 [after] 的後面；null 是移到最前面。
  Future<void> moveTracks(
    LocalPlaylistRef playlist,
    List<TrackRef> tracks, {
    TrackRef? after,
  }) {
    _open[playlist]?._edit((all) {
      final by = {for (final track in all) track.ref: track};
      final moving = tracks.toSet();
      final rest = [
        for (final track in all)
          if (!moving.contains(track.ref)) track,
      ];
      final at = after == null ? 0 : rest.indexWhere((t) => t.ref == after) + 1;
      return rest..insertAll(at, [for (final ref in tracks) ?by[ref]]);
    });
    return _change(
      (store) => store.moveTracks(playlist, tracks, after: after),
      songsOf: playlist,
    );
  }

  /// 整份播 [playlist]，取代佇列，並記一次。沒有歌、讀不到時回 false。
  Future<bool> play(LocalPlaylistRef playlist, {bool shuffle = false}) async {
    final plays = ref.read(listPlaysProvider.notifier);
    final fill = ref.read(queueProvider.notifier).playSource(playlist);
    var tracks = const <Track>[];
    try {
      tracks = await _store.tracks(playlist);
    } on Object catch (error) {
      _unreadable(error);
    }
    if (!ref.mounted || !fill.live) return true;
    if (tracks.isEmpty) {
      fill.finish();
      return false;
    }
    if (fill.start(tracks, shuffle: shuffle)) {
      plays.record(
        playlist,
        title: find(playlist)?.name ?? '',
        coverUrl: tracks.first.coverUrl,
        coverLargeUrl: tracks.first.coverLargeUrl,
      );
    }
    fill.finish();
    return true;
  }

  Future<T> _change<T>(
    Future<T> Function(PlaylistStore store) work, {
    LocalPlaylistRef? songsOf,
  }) async {
    _changes++;
    if (songsOf != null) _stale.add(songsOf);
    try {
      return await work(_store);
    } on PlaylistGone {
      rethrow;
    } on Object catch (error) {
      _log('Saving', error);
      rethrow;
    } finally {
      await _read().catchError(_unreadable);
    }
  }

  Future<void> _read() async {
    final changes = _changes;
    final store = _store;
    final stale = _stale.toSet();
    final all = await store.all();
    final songs = {
      for (final playlist in stale)
        if (_open.containsKey(playlist)) playlist: await store.tracks(playlist),
    };
    if (!ref.mounted || changes != _changes) return;
    _stale.removeAll(stale);
    state = all;
    for (final MapEntry(key: playlist, value: tracks) in songs.entries) {
      _open[playlist]?._show(tracks);
    }
  }

  void _unreadable(Object error) => _log('Reading', error);

  // 例外的內文有名稱與網址，只記型別與錯誤碼。
  void _log(String what, Object error) {
    if (!ref.mounted) return;
    ref
        .read(logProvider)
        .error('$what the playlists failed (${describeDatabaseError(error)})');
  }
}

/// [Playlists] 改了歌單就跟著變；沒有人看時丟掉。
class PlaylistTracks extends Notifier<List<Track>?> {
  PlaylistTracks(this.playlist);

  final LocalPlaylistRef playlist;

  @override
  List<Track>? build() {
    final playlists = ref.watch(playlistsProvider.notifier);
    playlists._open[playlist] = this;
    ref.onDispose(() {
      if (playlists._open[playlist] == this) playlists._open.remove(playlist);
    });
    playlists._stale.add(playlist);
    unawaited(playlists._read().catchError(playlists._unreadable));
    return null;
  }

  void _show(List<Track> tracks) {
    if (ref.mounted) state = tracks;
  }

  /// 先改畫面；還沒讀到時不動，等讀回來的。
  void _edit(List<Track> Function(List<Track> all) edit) {
    if (!ref.mounted) return;
    if (state case final now?) state = edit(now);
  }
}

extension LocalPlaylistSortKey on LocalPlaylistRef {
  /// 排序記在這個名字下（[playlistSortsProvider]）。
  String get sortKey => 'local/$id';
}
