import 'dart:async';

import 'package:flutter/services.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/cover_image.dart';
import 'package:fmp/playback/media_controls.dart';
import 'package:fmp/playback/playback.dart';

/// Windows 的系統媒體控制（SMTC）：runner 裡自己接的
/// （`windows/runner/media_controls.cpp`，事實 W7），經 `fmp/media` 頻道。
///
/// 送給 runner：
///
/// - `metadata` `{title, artist}`：換了曲目才送；runner 先清掉舊的再設（事實
///   W6）。
/// - `cover` `{png}`：這首的封面，抓好才送。不直接給網址：Windows 讀不了
///   webp（音源的縮圖多半是），所以在這裡轉成 PNG。
/// - `state` `{status, positionMs, durationMs?, canPrevious, canNext}`：
///   `status` 是 `playing`、`paused` 或 `changing`（解析、載入、緩衝中）；
///   長度不知道就不帶 `durationMs`，不能拖進度。
/// - `clear`：沒有正在播的曲目。
///
/// runner 送回 `command` `{name, positionMs?}`：`name` 是 `play`、`pause`、
/// `next`、`previous` 或 `seek`（帶 `positionMs`），其他按鈕不理。
///
/// runner 呼叫失敗時寫 warning，播放照常。
///
/// 那段 C++ 由 CMake 選項 `FMP_WINDOWS_SMTC` 決定編不編（預設編）；所以先用
/// [start] 問 `available`，沒人接就不啟用。
class WindowsMediaControls implements MediaControls {
  WindowsMediaControls._(this._log, this._loadCover) {
    _channel.setMethodCallHandler(_fromRunner);
  }

  /// runner 有接 `fmp/media` 就回傳接好的系統媒體控制；沒接（建置時沒打開
  /// `FMP_WINDOWS_SMTC`）或問失敗就寫一筆 warning、回傳 null。
  static Future<WindowsMediaControls?> start(
    Log log, {
    Future<Uint8List> Function(String url) loadCover = coverPng,
  }) async {
    try {
      if (await _channel.invokeMethod<bool>('available') == true) {
        return WindowsMediaControls._(log, loadCover);
      }
    } on MissingPluginException {
      log.warning(
        'Windows media controls are not built in (FMP_WINDOWS_SMTC is off); '
        'running without them',
      );
      return null;
    } on PlatformException catch (error, stackTrace) {
      log.warning(
        'Asking for the Windows media controls failed',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
    log.warning('The runner has no Windows media controls');
    return null;
  }

  static const _channel = MethodChannel('fmp/media');

  final Log _log;
  final Future<Uint8List> Function(String url) _loadCover;
  final _commands = StreamController<MediaCommand>.broadcast();

  /// 最後送過 `metadata` 的曲目；清掉後是 null。
  Track? _shownTrack;

  @override
  Stream<MediaCommand> get commands => _commands.stream;

  @override
  void show(NowPlaying? nowPlaying) {
    if (nowPlaying == null) {
      if (_shownTrack == null) return;
      _shownTrack = null;
      _invoke('clear');
      return;
    }
    final track = nowPlaying.track;
    if (track != _shownTrack) {
      _shownTrack = track;
      _invoke('metadata', {'title': track.title, 'artist': track.author});
      if (track.coverLargeUrl ?? track.coverUrl case final url?) {
        unawaited(_showCover(track, url));
      }
    }
    _invoke('state', {
      'status': switch (nowPlaying.status) {
        PlaybackStatus.resolving ||
        PlaybackStatus.loading ||
        PlaybackStatus.waitingForNetwork ||
        PlaybackStatus.buffering => 'changing',
        PlaybackStatus.playing => 'playing',
        PlaybackStatus.paused ||
        PlaybackStatus.completed ||
        PlaybackStatus.failed => 'paused',
      },
      'positionMs': nowPlaying.position.inMilliseconds,
      'durationMs': ?nowPlaying.duration?.inMilliseconds,
      'canPrevious': nowPlaying.canPrevious,
      'canNext': nowPlaying.canNext,
    });
  }

  Future<void> _showCover(Track track, String url) async {
    final Uint8List png;
    try {
      png = await _loadCover(url);
    } on Object catch (error) {
      // 例外的訊息常帶整個網址，只留型別。
      _log.warning(
        'Loading the cover for the media controls failed: ${error.runtimeType}',
      );
      return;
    }
    if (_shownTrack == track) _invoke('cover', {'png': png});
  }

  void _invoke(String method, [Map<String, Object>? arguments]) => unawaited(
    _channel.invokeMethod<void>(method, arguments).catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      _log.warning(
        'Updating the Windows media controls failed: $method',
        error: error,
        stackTrace: stackTrace,
      );
    }),
  );

  Future<void> _fromRunner(MethodCall call) async {
    if (call.method != 'command') return;
    final arguments = (call.arguments as Map).cast<String, Object?>();
    final command = switch (arguments['name']) {
      'play' => const PlayCommand(),
      'pause' => const PauseCommand(),
      'next' => const NextCommand(),
      'previous' => const PreviousCommand(),
      'seek' => switch (arguments['positionMs']) {
        final int ms => SeekCommand(Duration(milliseconds: ms)),
        _ => null,
      },
      _ => null,
    };
    if (command != null) _commands.add(command);
  }

  /// 不再收 runner 的指令；測試用。
  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(_commands.close());
  }
}
