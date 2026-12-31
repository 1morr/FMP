import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/remote_playlists/src/remote_playlist_reader.dart';

/// 整份播沒有做完：`error` 是原因，null 是歌單裡沒有歌；`queued` 首已經在佇列裡（0 是
/// 一首都沒有）。
typedef PlaylistPlayFailure = ({AppError? error, int queued});

final playRemotePlaylistProvider = Provider<PlayRemotePlaylist>(
  PlayRemotePlaylist.new,
);

/// 整份播一張遠端歌單：第一頁讀到就開始，其餘讀到就接在佇列裡同一份的後面；
/// 隨機時混進還沒播的（`Queue.fill`），讀完等於整張一起打亂，只有第一首一定是
/// 第一頁的。已經整張在手上時一次到位。現在聽不到的（[Track.access]）不放進佇列，也
/// 不去問音源。
///
/// 不跟著畫面：離開歌單頁照樣讀完。使用者改做別的事時由 `QueueFill` 擋下。
class PlayRemotePlaylist {
  PlayRemotePlaylist(this._ref);

  final Ref _ref;

  /// 讀不到時回傳原因；播了、或使用者改了主意是 null。第一批歌進了佇列時叫
  /// [onStarted]。
  Future<PlaylistPlayFailure?> call(
    RemotePlaylistRef playlist, {
    bool shuffle = false,
    void Function()? onStarted,
  }) async {
    final provider = remotePlaylistProvider(playlist);
    final fill = _ref.read(queueProvider.notifier).playSource(playlist);
    final changed = StreamController<void>.broadcast();

    /// 看過歌單的前幾首，與放進佇列的首數（聽不到的不放）。
    var seen = 0;
    var queued = 0;

    void give(RemotePlaylistState state) {
      if (state.tracks.length <= seen) return;
      final more = [
        for (final track in state.tracks.skip(seen))
          if (track.access == null) track,
      ];
      seen = state.tracks.length;
      if (more.isEmpty) return;
      if (queued > 0) {
        fill.add(more);
      } else if (fill.start(more, shuffle: shuffle)) {
        onStarted?.call();
      } else {
        return;
      }
      queued += more.length;
    }

    // 聽著它，畫面關掉時讀歌單的那個才不會跟著收掉。
    final subscription = _ref.listen(provider, (_, state) {
      // 開始之後才接；過期重讀完會整份換掉，那時已經全部給過了。
      if (seen > 0) give(state);
      changed.add(null);
    });
    try {
      final reader = _ref.read(provider.notifier);
      RemotePlaylistState now() => _ref.read(provider);
      while (now().tracks.isEmpty && now().loading) {
        await changed.stream.first;
        if (!_ref.mounted || !fill.live) return null;
      }
      // 上次失敗或第一頁整頁都聽不到：再讀。
      while (now().tracks.isEmpty && !now().atEnd) {
        await reader.readMore(byUser: true);
        if (!_ref.mounted || !fill.live) return null;
        if (now().error != null) break;
      }
      give(_ref.read(provider));
      // 第一頁都聽不到時接著找，找到能播的才開始。
      if (seen > 0) await reader.readWhile(() => fill.live);
      if (!_ref.mounted || !fill.live) return null;
      final state = _ref.read(provider);
      fill.finish();
      return switch (state.error) {
        // 整份都在手上，失敗的只是過期重讀。
        final error? when !state.atEnd => (error: error, queued: queued),
        _ when seen == 0 => (error: null, queued: 0),
        // 整張現在都聽不到；全是要付錢的才說會員有用。
        _ when queued == 0 => (
          error: Unavailable(
            state.tracks.any((t) => t.access == TrackAccess.unavailable)
                ? UnavailableReason.other
                : UnavailableReason.membershipRequired,
          ),
          queued: 0,
        ),
        _ => null,
      };
    } finally {
      subscription.close();
      unawaited(changed.close());
    }
  }
}
