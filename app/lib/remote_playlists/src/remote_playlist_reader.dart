import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart' show describeDatabaseError;
import 'package:fmp/data/remote_playlist_store.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/src/source_access.dart';

/// 打開的一張遠端歌單，讀到哪算哪。
class RemotePlaylistState {
  const RemotePlaylistState({
    this.playlist,
    this.tracks = const [],
    this.unavailableCount = 0,
    this.atEnd = false,
    this.loading = false,
    this.error,
    this.fetchedAt,
  });

  /// 第一頁（或快取）回來前是 null。
  final RemotePlaylist? playlist;

  /// 讀到的，照歌單的順序；只會往後加，過期重讀完才整份換掉。
  final List<Track> tracks;

  /// 讀過的頁裡聽不到的首數。
  final int unavailableCount;

  /// 沒有下一頁了。
  final bool atEnd;
  final bool loading;

  /// 最近一次讀失敗的原因；讀到的照樣留著。
  final AppError? error;

  /// 讀完的時間；還沒讀完是 null。
  final DateTime? fetchedAt;

  /// 讀完了，但讀到的加上聽不到的和標示的不一樣：說不出少了哪些，畫面只寫讀到
  /// 幾首。
  bool get countMismatch =>
      atEnd &&
      playlist?.trackCount != null &&
      tracks.length + unavailableCount != playlist!.trackCount;

  RemotePlaylistState _copyWith({bool? loading, AppError? Function()? error}) =>
      RemotePlaylistState(
        playlist: playlist,
        tracks: tracks,
        unavailableCount: unavailableCount,
        atEnd: atEnd,
        loading: loading ?? this.loading,
        error: error == null ? this.error : error(),
        fetchedAt: fetchedAt,
      );
}

final remotePlaylistProvider = NotifierProvider.autoDispose
    .family<RemotePlaylistReader, RemotePlaylistState, RemotePlaylistRef>(
      RemotePlaylistReader.new,
    );

/// 一頁一頁讀一張遠端歌單：打開只讀第一頁，之後呼叫 [readMore]。所以可以先播
/// 第一頁、後面邊播邊讀。整張讀完才存快取；過期的先給舊的，在背景重讀完才換。
class RemotePlaylistReader extends Notifier<RemotePlaylistState> {
  RemotePlaylistReader(this._ref);

  final RemotePlaylistRef _ref;

  String? _next;
  Future<void>? _reading;

  @override
  RemotePlaylistState build() {
    _next = null;
    _reading = _open().whenComplete(() => _reading = null);
    return const RemotePlaylistState(loading: true);
  }

  Future<void> _open() async {
    // 先讓 build 回傳，下面才能讀寫 state。
    await Future<void>.value();
    if (!ref.mounted) return;
    final now = ref.read(remotePlaylistsClockProvider)();
    RemotePlaylistContents? saved;
    try {
      saved = await ref.read(remotePlaylistStoreProvider)?.open(_ref, now);
    } on Object catch (error) {
      if (!ref.mounted) return;
      _warn('Loading the saved playlist', error);
    }
    if (!ref.mounted) return;
    if (saved == null) return _readPage(byUser: false);
    final stale = now.difference(saved.fetchedAt) > remotePlaylistStaleAfter;
    state = RemotePlaylistState(
      playlist: saved.playlist,
      tracks: saved.tracks,
      unavailableCount: saved.unavailableCount,
      atEnd: true,
      fetchedAt: saved.fetchedAt,
      loading: stale,
    );
    if (stale) await _reread(byUser: false);
  }

  /// 讀下一頁；正在讀時等它，讀完了什麼都不做。[byUser] 是使用者按了重試：限流
  /// 停著時也試一次。
  Future<void> readMore({bool byUser = false}) {
    if (_reading case final reading?) return reading;
    if (state.atEnd) return Future.value();
    return _reading = _readPage(byUser: byUser)
        .whenComplete(() => _reading = null);
  }

  /// 使用者按重新整理：從頭讀完才換掉現在的；失敗時現在的不動。
  Future<void> refresh() async {
    await _reading;
    if (!ref.mounted) return;
    if (!state.atEnd) return readMore(byUser: true);
    await (_reading ??= _reread(byUser: true)
        .whenComplete(() => _reading = null));
  }

  Future<void> _readPage({required bool byUser}) async {
    state = state._copyWith(loading: true, error: () => null);
    final RemotePlaylistState read;
    try {
      read = await _append(state, byUser: byUser);
    } on AppError catch (error) {
      if (!ref.mounted) return;
      state = state._copyWith(loading: false, error: () => error);
      return;
    }
    if (!ref.mounted) return;
    state = read;
    if (read.atEnd) await _finish(read);
  }

  Future<void> _reread({required bool byUser}) async {
    state = state._copyWith(loading: true, error: () => null);
    var read = const RemotePlaylistState();
    try {
      _next = null;
      while (!read.atEnd) {
        read = await _append(read, byUser: byUser);
        if (!ref.mounted) return;
      }
    } on AppError catch (error) {
      if (!ref.mounted) return;
      state = state._copyWith(loading: false, error: () => error);
      return;
    }
    state = read;
    await _finish(read);
  }

  /// 讀一頁接在 [before] 後面。
  Future<RemotePlaylistState> _append(
    RemotePlaylistState before, {
    required bool byUser,
  }) async {
    final token = _next;
    final page = await ref.read(sourceAccessProvider).run(
      _ref.pluginId,
      () async {
        final host = await ref.read(pluginHostProvider.future);
        final plugin = host.plugins
            .where((p) => p.manifest.id == _ref.pluginId)
            .firstOrNull;
        if (plugin == null) throw const Unsupported();
        return plugin.readPlaylist(_ref, pageToken: token);
      },
      byUser: byUser,
    );
    // 同一個權杖或空的一頁再問也不會前進，當成讀完；首數對不對另外算。
    final next = page.nextPageToken;
    final stuck =
        next == token || (page.tracks.isEmpty && page.unavailableCount == 0);
    _next = stuck ? null : next;
    final atEnd = _next == null;
    return RemotePlaylistState(
      playlist: page.playlist ?? before.playlist,
      tracks: List.unmodifiable([...before.tracks, ...page.tracks]),
      unavailableCount: before.unavailableCount + page.unavailableCount,
      atEnd: atEnd,
      fetchedAt: atEnd && ref.mounted
          ? ref.read(remotePlaylistsClockProvider)()
          : null,
    );
  }

  Future<void> _finish(RemotePlaylistState read) async {
    if (read.countMismatch) {
      ref
          .read(logProvider)
          .warning(
            'playlist $_ref: read ${read.tracks.length} and '
            '${read.unavailableCount} unavailable, but the source says '
            '${read.playlist!.trackCount}',
          );
    }
    try {
      await ref
          .read(remotePlaylistStoreProvider)
          ?.save(
            RemotePlaylistContents(
              playlist: read.playlist!,
              tracks: read.tracks,
              unavailableCount: read.unavailableCount,
              fetchedAt: read.fetchedAt!,
            ),
            read.fetchedAt!,
          );
    } on Object catch (error) {
      if (ref.mounted) _warn('Saving the playlist', error);
    }
  }

  void _warn(String what, Object error) => ref
      .read(logProvider)
      .warning('$what $_ref failed: ${describeDatabaseError(error)}');
}
