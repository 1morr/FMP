import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/plugins/plugins.dart';

/// 現在幾點；快取多舊、限流停到什麼時候看它。測試換成假的時鐘。
final remotePlaylistsClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// 推薦歌單與歌單內容比這個舊就重抓（ARCHITECTURE〈快取〉）。
const remotePlaylistStaleAfter = Duration(hours: 24);

/// 被限流的音源這麼久不自動請求；使用者按重試不受限。
const rateLimitPause = Duration(minutes: 30);

final sourceAccessProvider = Provider<SourceAccess>(
  (ref) => SourceAccess(
    ref.watch(remotePlaylistsClockProvider),
    ref.watch(logProvider),
  ),
);

/// 推薦與讀歌單共用的入口：一個音源說太頻繁，兩邊都停。只記在記憶體。
class SourceAccess {
  SourceAccess(this._now, this._log);

  final DateTime Function() _now;
  final Log _log;
  final _pausedUntil = <String, DateTime>{};

  /// 對 [pluginId] 做 [request]。還在停的時候不送，直接丟 [RateLimited]，除非是
  /// 使用者自己要的（[byUser]）。錯誤一律以 [AppError] 丟出；分類以外的是程式
  /// 錯誤，細節寫 log。
  Future<T> run<T>(
    String pluginId,
    Future<T> Function() request, {
    required bool byUser,
  }) async {
    final until = _pausedUntil[pluginId];
    if (!byUser && until != null && _now().isBefore(until)) {
      throw const RateLimited();
    }
    try {
      final result = await request();
      // 自動的那次可能是被限流之前就送出去的，不能算它好了。
      if (byUser) _pausedUntil.remove(pluginId);
      return result;
    } on AppError catch (error) {
      // 要求驗證、整個擋掉也是音源不要再收到請求了。
      if (error is RateLimited ||
          error is VerificationRequired ||
          error is SourceBlocked) {
        _pausedUntil[pluginId] = _now().add(rateLimitPause);
      }
      rethrow;
    } catch (error, stackTrace) {
      _log.error(
        'Asking $pluginId for playlists failed',
        error: error,
        stackTrace: stackTrace,
      );
      throw const ParseFailure();
    }
  }
}

final playlistPagesProvider = Provider<PlaylistPages>(PlaylistPages.new);

/// 向插件要歌單的一頁。不跟著畫面關掉：關了馬上再打開同一張，接著等原來那個請求。
class PlaylistPages {
  PlaylistPages(this._ref);

  final Ref _ref;
  final _inFlight =
      <(RemotePlaylistRef, String?), Future<RemotePlaylistPage>>{};

  /// 重讀到上限還沒完的歌單，在這之前不自動重讀。
  final _rereadAfter = <RemotePlaylistRef, DateTime>{};

  Future<RemotePlaylistPage> read(
    RemotePlaylistRef playlist,
    String? token, {
    required bool byUser,
  }) => _inFlight[(playlist, token)] ??= _ref
      .read(sourceAccessProvider)
      .run(playlist.pluginId, () async {
        final host = await _ref.read(pluginHostProvider.future);
        final plugin = host.plugins
            .where((p) => p.manifest.id == playlist.pluginId)
            .firstOrNull;
        if (plugin == null) throw const Unsupported();
        return plugin.readPlaylist(playlist, pageToken: token);
      }, byUser: byUser)
      .whenComplete(() {
        // 不能回傳 remove 的結果：那就是這個 Future，會等自己。
        _inFlight.remove((playlist, token));
      });

  bool mayReread(RemotePlaylistRef playlist, DateTime now) =>
      !(_rereadAfter[playlist]?.isAfter(now) ?? false);

  void gaveUp(RemotePlaylistRef playlist, DateTime now) =>
      _rereadAfter[playlist] = now.add(remotePlaylistStaleAfter);
}
