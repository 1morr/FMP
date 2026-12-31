import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/playback/network_check.dart';

/// 沒有網路時多久看一次回來了沒有；測試縮短它。
final chartsRetryEveryProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 5),
);

/// 有榜的頁面在 build 裡叫：看得到這一頁時榜自己保持新的（[chartsUpkeepProvider]）。
/// 整個被別頁或播放頁蓋住時停下，回來時從頭再看一次。
void keepChartsFresh(BuildContext context, WidgetRef ref) {
  // 被整頁蓋住的那一頁 TickerMode 是關的；選單與對話框不算。
  if (TickerMode.valuesOf(context).enabled) ref.watch(chartsUpkeepProvider);
}

/// 開始時與切回 App 時重抓過期的榜；有榜因為連不到而抓不到時，隔一下看一次網路，
/// 回來了就重抓。
///
/// 整個沒有網路時一直是同樣的間隔。有網路、榜卻還是抓不到（只有那個音源連不到，或它
/// 自己壞了）時間隔每次加倍；使用者重試或切回 App 就從頭算。App 不在畫面上時不看。
final chartsUpkeepProvider = Provider.autoDispose<void>((ref) {
  final every = ref.watch(chartsRetryEveryProvider);
  // 五秒的話是十分鐘。
  final longest = every * 120;
  var wait = every;
  Timer? timer;
  var shown = switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
    _ => false,
  };
  bool watching() => ref.mounted && shown;

  Future<void> refresh() => ref.read(chartsProvider.notifier).refreshStale();

  /// [hosts] 裡有沒有連得到的；null 是插件沒說要連哪裡，當成連得到。
  Future<bool> anyReachable(Iterable<String?> hosts) async {
    for (final host in hosts) {
      if (host == null) return true;
      if (await ref.read(networkCheckProvider).reaches(host)) return true;
      if (!watching()) return false;
    }
    return false;
  }

  late final void Function() schedule;
  Future<void> look() async {
    final charts = ref.read(chartsProvider);
    final down = {for (final m in charts.unreachable) m.id: m.apiHost};
    if (down.isEmpty) return;
    final back = await anyReachable(down.values);
    if (!watching()) return;
    // 別的音源也連不到才是沒有網路。
    final online =
        back ||
        await anyReachable({
          for (final c in charts.charts)
            if (!down.containsKey(c.manifest.id)) c.manifest.apiHost,
        });
    if (!watching()) return;
    if (online) wait = wait * 2 > longest ? longest : wait * 2;
    if (back) await refresh();
    if (watching()) schedule();
  }

  schedule = () {
    timer?.cancel();
    if (!shown || ref.read(chartsProvider).unreachable.isEmpty) return;
    timer = Timer(wait, () => unawaited(look()));
  };

  void restart() {
    wait = every;
    schedule();
  }

  ref
    ..listen(
      chartsProvider.select(
        (s) => (
          down: s.unreachable.isNotEmpty,
          busy: s.charts.any((c) => c.loading),
        ),
      ),
      (_, now) {
        if (now.down) {
          if (!(timer?.isActive ?? false)) schedule();
        } else if (!now.busy) {
          // 從沒抓到過的榜重抓的途中也不算連不到，等它抓完才算恢復。
          timer?.cancel();
          wait = every;
        }
      },
      fireImmediately: true,
    )
    ..listen(chartsAskedProvider, (_, _) => restart());

  final app = AppLifecycleListener(
    onHide: () {
      shown = false;
      timer?.cancel();
    },
    onShow: () {
      shown = true;
      restart();
    },
    onResume: () {
      restart();
      unawaited(refresh());
    },
  );
  // 等這一輪 build 完才改得了別的 provider。
  scheduleMicrotask(() {
    if (watching()) unawaited(refresh());
  });
  ref.onDispose(() {
    timer?.cancel();
    app.dispose();
  });
});
