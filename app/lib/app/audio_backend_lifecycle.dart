import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:fmp/core/log/log.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/playback/volume.dart';

/// 結束前最多等存檔這麼久。
const exitSaveLimit = Duration(seconds: 2);

/// 釋放音訊後端的動作：後端建起來時由 [audioBackendOverride] 登記，沒播過就
/// 沒有。
class _BackendRelease {
  Future<void> Function()? run;
}

final _backendReleaseProvider = Provider((_) => _BackendRelease());

/// `main` 用的 [audioBackendProvider]：第一次播放時用 [create] 建後端，登記給
/// [ExitGuard] 在 App 結束前釋放。後端只釋放一次。
Override audioBackendOverride(AudioBackend Function() create) =>
    audioBackendProvider.overrideWith((ref) {
      final backend = create();
      Future<void>? disposing;
      Future<void> dispose() => disposing ??= backend.dispose();
      ref.watch(_backendReleaseProvider).run = dispose;
      ref.onDispose(dispose);
      return backend;
    });

/// 包在 App 的根：App 要結束時（例如 Windows 關視窗）先釋放音訊後端，再等
/// 排著的存檔（佇列、進度與音量）寫完（最多 [exitSaveLimit]，寫不進去也照樣結束），然後結束。
///
/// 不先釋放的話，media_kit 的 libmpv 執行緒在 Dart VM 關掉後還呼叫 FFI
/// callback，整個行程崩潰（brief 事實 W11）。
class ExitGuard extends ConsumerStatefulWidget {
  const ExitGuard({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<ExitGuard> createState() => _ExitGuardState();
}

class _ExitGuardState extends ConsumerState<ExitGuard> {
  late final AppLifecycleListener _exit;

  @override
  void initState() {
    super.initState();
    _exit = AppLifecycleListener(onExitRequested: _onExitRequested);
  }

  Future<AppExitResponse> _onExitRequested() async {
    try {
      await ref.read(_backendReleaseProvider).run?.call();
    } catch (error) {
      // 只記型別：內文可能有串流網址。釋放不了也還是要等存檔。
      ref
          .read(logProvider)
          .warning('Releasing the audio backend failed (${error.runtimeType})');
    }
    // 佇列、音量與播放紀錄一起等，共用同一個上限。
    await Future.wait([
      ?ref.read(queueSaverProvider)?.idle,
      ref.read(volumeProvider.notifier).idle,
      ref.read(playHistoryProvider.notifier).idle,
    ]).timeout(
      exitSaveLimit,
      onTimeout: () {
        ref.read(logProvider).warning('Quitting before everything was saved');
        return const [];
      },
    );
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    _exit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
