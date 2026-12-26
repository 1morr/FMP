import 'dart:io';

import 'package:fmp/core/log/log.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/just_audio_backend.dart';
import 'package:fmp/playback/backends/media_kit_backend.dart';
import 'package:fmp/playback/backends/relay/stream_relay.dart';
import 'package:fmp/playback/backends/relayed_backend.dart';

/// 依平台組出音訊後端（brief〈播放〉、事實 K1）：Windows 用 media_kit，其他
/// 平台用 just_audio，前面都接本機轉送（[RelayedBackend]）。依賴規則只准
/// `platform/` 判斷平台（architecture〈依賴規則〉）。
///
/// Apple 平台的 AVPlayer 把單檔 fragmented MP4 包成 HLS 播（ADR 0040）。[now]
/// 換掉時鐘，給測試用。
AudioBackend createAudioBackend(Log log, {DateTime Function()? now}) =>
    RelayedBackend(
      relay: StreamRelay(
        hls: Platform.isIOS || Platform.isMacOS,
        now: now ?? DateTime.now,
        onEvent: log.info,
      ),
      // 事實 W5：libmpv 不能頻繁銷毀，壞了也重用同一個。
      replacePlayers: !Platform.isWindows,
      createPlayer: () => Platform.isWindows
          ? MediaKitBackend(
              onMpvOptions: (error) => error == null
                  ? log.info('mpv options set: ${MediaKitBackend.mpvOptions}')
                  : log.warning('Setting mpv options failed', error: error),
            )
          : JustAudioBackend(),
    );
