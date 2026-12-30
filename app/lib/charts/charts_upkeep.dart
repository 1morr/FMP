import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/playback/network_check.dart';

/// 沒有網路時多久看一次回來了沒有；測試縮短它。
final chartsRetryEveryProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 5),
);

/// 有榜的頁面開著時 watch 它：切回 App 時重抓過期的榜；有榜因為沒有網路抓不到
/// 時，隔一下看一次網路，回來了就重抓。
///
/// 連得到音源的主機、榜卻還是抓不到（多半是音源自己壞了）時，間隔每次加倍，不會
/// 一直向它要。App 不在畫面上時不看，回來時會重抓。
final chartsUpkeepProvider = Provider.autoDispose<void>((ref) {
  final every = ref.watch(chartsRetryEveryProvider);
  final longest = every * 60;
  var wait = every;
  Timer? timer;

  Future<void> refresh() => ref.read(chartsProvider.notifier).refreshStale();

  late final void Function() schedule;
  Future<void> look() async {
    final missing = ref
        .read(chartsProvider)
        .charts
        .where((c) => c.error is NetworkError)
        .firstOrNull;
    if (missing == null) return;
    final host = missing.manifest.apiHost;
    if (host != null && !await ref.read(networkCheckProvider).reaches(host)) {
      if (ref.mounted) schedule();
      return;
    }
    if (!ref.mounted) return;
    wait = wait * 2 > longest ? longest : wait * 2;
    await refresh();
    if (ref.mounted) schedule();
  }

  schedule = () {
    timer?.cancel();
    if (!ref.read(chartsProvider).offline) return;
    timer = Timer(wait, () => unawaited(look()));
  };

  ref.listen(
    chartsProvider.select(
      (s) => (offline: s.offline, busy: s.charts.any((c) => c.loading)),
    ),
    (_, now) {
      if (now.offline) {
        if (!(timer?.isActive ?? false)) schedule();
      } else if (!now.busy) {
        // 從沒抓到過的榜重抓的途中也不算沒有網路，等它抓完才算恢復。
        timer?.cancel();
        wait = every;
      }
    },
    fireImmediately: true,
  );

  final app = AppLifecycleListener(
    onHide: () => timer?.cancel(),
    onResume: () {
      wait = every;
      schedule();
      unawaited(refresh());
    },
  );
  ref.onDispose(() {
    timer?.cancel();
    app.dispose();
  });
});
