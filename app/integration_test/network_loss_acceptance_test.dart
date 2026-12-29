import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/no_network.dart';
import 'acceptance/slice_api.dart';
import 'acceptance/world.dart';

/// 斷網與網址壞掉的驗收（決定 0155）：這個平台真的音訊後端，假的 CDN 與假的
/// 音源照情境斷線。CDN 開頭給得快、之後只比播放快一點，播放器才不會一次緩衝
/// 整首、斷網後幾秒就播完手上的。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  installNoNetworkGuard(allowLoopback: true);

  Song song(String id, {int seconds = 180}) => Song('BV1ab411c7$id', seconds)
    ..bytesPerSecond = 3000
    ..burst = 40000;

  void scenario(
    String name,
    List<Song> songs,
    Future<void> Function(World w, List<Song> l) body, {
    int seconds = 90,
  }) => test(name, () async {
    final w = await World.start(songs);
    try {
      await body(w, songs);
    } finally {
      await w.close();
    }
  }, timeout: Timeout(Duration(seconds: seconds)));

  /// 播第一首幾秒、斷網，等手上的播完；回傳停住的位置。
  Future<Duration> playUntilDry(World w, List<Song> l, Outage how) async {
    w.play(l);
    await w.sounding(0, from: const Duration(seconds: 3));
    w.disconnect(how);
    await w.until(
      () => w.s.status != SliceStatus.playing,
      '手上的播完',
      seconds: 45,
    );
    return w.s.position;
  }

  /// 停在第 [index] 首的 [at] 等，持續 [seconds] 秒。
  Future<void> waits(World w, int index, Duration at, int seconds) async {
    final end = w.ms + seconds * 1000;
    while (w.ms < end) {
      expect(w.s.index, index, reason: '離開了原本那首');
      expect(w.s.status, SliceStatus.loading);
      expect((w.s.position - at).inMilliseconds.abs(), lessThan(1000));
      await w.wait(50);
    }
    expect(w.sawFailed, isFalse);
  }

  /// 網路回來，5 秒內從 [at] 接著播。
  Future<void> resumesBy5s(World w, int index, Duration at) async {
    final back = w.ms;
    w.reconnect();
    await w.until(
      () => w.s.index == index && w.s.status == SliceStatus.playing,
      '接著播',
      seconds: 5,
    );
    // ignore: avoid_print
    print('MEASURE network_back_ms ${w.ms - back}');
    expect((w.s.position - at).inMilliseconds.abs(), lessThan(2000));
    await w.sounding(index);
  }

  for (final how in Outage.values) {
    scenario('斷網（${how.name}）30 秒：停在原地等，回來自己接著播', [song('a1'), song('a2')], (
      w,
      l,
    ) async {
      final at = await playUntilDry(w, l, how);
      final dry = w.ms;
      await waits(w, 0, at, 30);
      expect(
        w.requestedAt.where((t) => t >= dry).length,
        lessThanOrEqualTo(1),
        reason: '等待時向音源要太多次',
      );
      await resumesBy5s(w, 0, at);
    }, seconds: 150);
  }

  scenario('斷網比緩衝短：聲音不斷', [song('b1')], (w, l) async {
    w.play(l);
    await w.sounding(0, from: const Duration(seconds: 8), seconds: 30);
    w.log.clear();
    w.disconnect(Outage.refused);
    await w.wait(3000);
    w.reconnect();
    await w.wait(15000);
    expect(w.log.map((e) => e.$2.status).toSet(), {SliceStatus.playing});
  });

  scenario('等的時候按暫停：回來後不出聲，再按播放從那裡播', [song('c1')], (w, l) async {
    final at = await playUntilDry(w, l, Outage.refused);
    await waits(w, 0, at, 3);
    unawaited(w.slice.pause());
    await w.wait(500);
    expect(w.s.status, SliceStatus.paused);
    w.log.clear();
    w.reconnect();
    await w.wait(6000);
    expect(w.log.any((e) => e.$2.status == SliceStatus.playing), isFalse);
    unawaited(w.slice.resume());
    await w.sounding(0);
    expect((w.s.position - at).inMilliseconds.abs(), lessThan(3000));
  });

  scenario('等的時候按下一首：在那首等，回來從頭播', [song('d1'), song('d2'), song('d3')], (
    w,
    l,
  ) async {
    final at = await playUntilDry(w, l, Outage.refused);
    await waits(w, 0, at, 3);
    unawaited(w.slice.next());
    await w.until(() => w.s.index == 1, '換到第二首');
    unawaited(w.slice.next());
    await w.until(() => w.s.index == 2, '換到第三首');
    await waits(w, 2, Duration.zero, 6);
    await resumesBy5s(w, 2, Duration.zero);
  });

  scenario(
    '斷網時這首播完：預載的下一首有多少播多少，再停在那裡等',
    [
      Song('BV1ab411c7i1', 20), // 一次給完，播放器才會去抓下一首。
      song('i2'),
    ],
    (w, l) async {
      w.play(l);
      await w.sounding(0, from: const Duration(seconds: 12), seconds: 30);
      w.disconnect(Outage.refused);
      await w.sounding(1, seconds: 20);
      await w.until(
        () => w.s.status == SliceStatus.loading,
        '預載的播完',
        seconds: 60,
      );
      final at = w.s.position;
      // ignore: avoid_print
      print('MEASURE preload_played_ms ${at.inMilliseconds}');
      expect(at, greaterThan(const Duration(seconds: 1)));
      await waits(w, 1, at, 5);
      await resumesBy5s(w, 1, at);
    },
  );

  scenario('斷網時點一首新的：停在那首等，回來播', [song('e1')], (w, l) async {
    w.disconnect(Outage.silent);
    w.play(l);
    await w.wait(500);
    await waits(w, 0, Duration.zero, 8);
    await resumesBy5s(w, 0, Duration.zero);
  });

  scenario('斷網時點歌，1.5 秒就回來而那條連線沒接回來：還是播這首', [song('j1'), song('j2')], (
    w,
    l,
  ) async {
    w.disconnect(Outage.silent);
    w.play(l);
    await w.wait(1500);
    w.reconnect();
    // 卡住的那次 15 秒才逾時，之後再問一次。
    await w.sounding(0, seconds: 20);
    expect(w.sawFailed, isFalse);
    expect(w.log.every((e) => (e.$2.index ?? 0) <= 0), isTrue);
  });

  scenario('只有主網址連不上：換備用的接著播，不向音源多要', [song('f1')..backup = true, song('f2')], (
    w,
    l,
  ) async {
    w.play(l);
    await w.sounding(0, from: const Duration(seconds: 3));
    l[0].mainDown = true;
    await w.sounding(0, from: const Duration(seconds: 40), seconds: 50);
    expect(w.s.position.inSeconds, lessThan(46));
    expect(w.sawFailed, isFalse);
    expect(l[0].resolves, 1);
  });

  scenario(
    '主網址與備用的都連不上：要一次新的，再不行跳下一首',
    [
      song('g1')
        ..backup = true
        ..mainDown = true
        ..backupDown = true,
      song('g2'),
    ],
    (w, l) async {
      w.play(l);
      await w.sounding(1, seconds: 60);
      expect(l[0].resolves, 2);
    },
  );

  scenario('播不了之後再按播放：從剛才的位置', [song('h1')..backup = true], (w, l) async {
    w.play(l);
    await w.sounding(0, from: const Duration(seconds: 3));
    l[0]
      ..mainDown = true
      ..backupDown = true;
    await w.until(() => w.s.status == SliceStatus.failed, '播不了', seconds: 80);
    final at = w.s.position;
    expect(at, greaterThan(const Duration(seconds: 3)));
    l[0]
      ..mainDown = false
      ..backupDown = false;
    unawaited(w.slice.resume());
    await w.sounding(0, from: at - const Duration(seconds: 1));
    expect((w.s.position - at).inMilliseconds.abs(), lessThan(3000));
  }, seconds: 130);
}
