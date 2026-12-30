import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart' show describeDatabaseError;
import 'package:fmp/data/remote_playlist_store.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/remote_playlists/src/source_access.dart';

/// 一張歌單最多讀幾首（連聽不到的）、幾頁：音源一直給下一頁時要停得下來。
///
/// YouTube 一張最多 5,000 首，多數音樂服務是 10,000，所以放得下真的歌單。讀 10,000
/// 首，網易雲要 50 頁、YouTube 要 100 頁；頁數留一倍，給每頁都沒滿的。
const maxPlaylistTracks = 10000;
const maxPlaylistPages = 200;

/// 打開的一張遠端歌單，讀到哪算哪。
class RemotePlaylistState {
  const RemotePlaylistState({
    this.playlist,
    this.tracks = const [],
    this.unavailableCount = 0,
    this.atEnd = false,
    this.stoppedEarly = false,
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

  /// 不會再有下一頁：讀完了，或 [stoppedEarly]。
  final bool atEnd;

  /// 音源說還有，但到了上限或沒有前進，不再往下讀。
  final bool stoppedEarly;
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

  /// 沒有讀到整張，畫面不能說這就是全部。
  bool get isIncomplete => stoppedEarly || countMismatch;

  RemotePlaylistState _copyWith({bool? loading, AppError? Function()? error}) =>
      RemotePlaylistState(
        playlist: playlist,
        tracks: tracks,
        unavailableCount: unavailableCount,
        atEnd: atEnd,
        stoppedEarly: stoppedEarly,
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
/// 第一頁、後面邊播邊讀。讀到不能再讀才存快取；過期的先給舊的，在背景重讀完才換。
class RemotePlaylistReader extends Notifier<RemotePlaylistState> {
  RemotePlaylistReader(this._ref);

  final RemotePlaylistRef _ref;

  String? _next;

  /// 這一輪從第一頁起用過的權杖（第一頁是 null），個數就是頁數。
  final _asked = <String?>{};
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
      stoppedEarly: saved.stoppedEarly,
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

  /// 一路讀到最後，每頁之間停一下（[playlistPageGapProvider]）；[wanted] 變成
  /// false、讀不到或畫面都關了就停。
  Future<void> readWhile(bool Function() wanted) async {
    while (ref.mounted && wanted() && !state.atEnd) {
      await readMore();
      if (!ref.mounted || state.error != null || state.atEnd) return;
      await Future<void>.delayed(ref.read(playlistPageGapProvider));
    }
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
    if (read.stoppedEarly && !state.stoppedEarly) {
      // 手上那份是整張的，不拿沒讀完的換掉它；算剛讀過，明天再試。
      state = state._copyWith(
        loading: false,
        error: () => const ParseFailure(),
      );
      return _save(state, read.fetchedAt!);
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
    if (token == null) _asked.clear();
    final page = await ref
        .read(playlistPagesProvider)
        .read(_ref, token, byUser: byUser);
    _asked.add(token);
    final unavailable = before.unavailableCount + page.unavailableCount;
    final tracks = [...before.tracks, ...page.tracks];
    final next = page.nextPageToken;
    // 給過的權杖或空的一頁，再問也不會前進。
    final stoppedEarly =
        next != null &&
        (_asked.contains(next) ||
            (page.tracks.isEmpty && page.unavailableCount == 0) ||
            _asked.length >= maxPlaylistPages ||
            tracks.length + unavailable >= maxPlaylistTracks);
    if (stoppedEarly && ref.mounted) {
      ref
          .read(logProvider)
          .warning(
            'playlist $_ref: stopped reading after ${_asked.length} pages, '
            '${tracks.length} tracks and $unavailable unavailable; '
            'the source says there is more',
          );
    }
    _next = stoppedEarly ? null : next;
    final atEnd = _next == null;
    return RemotePlaylistState(
      playlist: page.playlist ?? before.playlist,
      tracks: List.unmodifiable(tracks),
      unavailableCount: unavailable,
      atEnd: atEnd,
      stoppedEarly: stoppedEarly,
      fetchedAt: atEnd && ref.mounted
          ? ref.read(remotePlaylistsClockProvider)()
          : null,
    );
  }

  Future<void> _finish(RemotePlaylistState read) async {
    if (read.countMismatch && !read.stoppedEarly) {
      ref
          .read(logProvider)
          .warning(
            'playlist $_ref: read ${read.tracks.length} and '
            '${read.unavailableCount} unavailable, but the source says '
            '${read.playlist!.trackCount}',
          );
    }
    await _save(read, read.fetchedAt!);
  }

  Future<void> _save(RemotePlaylistState read, DateTime at) async {
    try {
      await ref
          .read(remotePlaylistStoreProvider)
          ?.save(
            RemotePlaylistContents(
              playlist: read.playlist!,
              tracks: read.tracks,
              unavailableCount: read.unavailableCount,
              stoppedEarly: read.stoppedEarly,
              fetchedAt: at,
            ),
            at,
          );
    } on Object catch (error) {
      if (ref.mounted) _warn('Saving the playlist', error);
    }
  }

  void _warn(String what, Object error) => ref
      .read(logProvider)
      .warning('$what $_ref failed: ${describeDatabaseError(error)}');
}
