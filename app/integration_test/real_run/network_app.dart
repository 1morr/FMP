import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/audio_backend_lifecycle.dart';
import 'package:fmp/app/i18n/language.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/app/storage_notice.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/platform/background_time.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/platform/log_directory.dart';
import 'package:fmp/platform/orientation.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/scratch_data.dart';
import '../acceptance/world.dart';
import 'driver.dart';

/// 斷網的情境共用（決定 0155）：照 `main` 組出整個 App（真的資料庫、真的音訊
/// 後端），音源與 CDN 是本機的 [World]，由情境決定什麼時候斷線；不動這台機器的
/// 網路。`fresh: false` 接著上一個情境的資料開，就是重開 App。
class NetworkApp {
  NetworkApp._(this.run, this.world);

  final RealRun run;
  final World world;

  WidgetTester get tester => run.tester;

  static final songs = [
    for (final (id, title) in [('x1', '甲歌'), ('x2', '乙歌'), ('x3', '丙歌')])
      (
        song: Song('BV1ab411c7$id', 900)
          ..bytesPerSecond = 3000
          ..burst = 40000,
        title: title,
      ),
  ];

  static Track track(int i) => Track(
    ref: TrackRef(pluginId: 'bilibili', trackId: songs[i].song.id),
    title: songs[i].title,
    author: '測試歌手',
    duration: Duration(seconds: songs[i].song.seconds),
  );

  static Future<NetworkApp> open(
    WidgetTester tester, {
    required bool fresh,
  }) async {
    await useScratchData(
      fresh: fresh,
      howToRun: 'Run this with `dart run tool/real_run.dart`.',
    );
    final world = (await tester.runAsync(
      () => World.serve([for (final s in songs) s.song]),
    ))!;
    await lockPhoneToPortrait();
    final data = await appDataDirectory();
    final log = (await tester.runAsync(
      () => Log.open(logDirectory(data), minimumLevel: LogLevel.debug),
    ))!;
    final storage = (await tester.runAsync(
      () async => openStorage(await databaseFile(data), log),
    ))!;
    LanguageSetting.applySaved(storage.settings);
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    DateTime now() => DateTime.now().add(world.skew);
    final host = PluginHost(
      bundles: await loadBundledPlugins(rootBundle),
      log: log,
      httpAdapter: _Source(world),
      allowLoopbackMedia: true,
    );
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          pluginHostProvider.overrideWith((_) => host),
          appDatabaseProvider.overrideWithValue(storage.database),
          savedQueueProvider.overrideWithValue(storage.saved),
          savedSettingsProvider.overrideWithValue(storage.settings),
          storageNoticeProvider.overrideWithValue(storage.notice),
          networkCheckProvider.overrideWithValue(world),
          playbackClockProvider.overrideWithValue(now),
          backgroundTimeProvider.overrideWithValue(createBackgroundTime()),
          audioBackendOverride(() => createAudioBackend(log, now: now)),
        ],
      ),
    );
    final app = NetworkApp._(RealRun.attach(tester), world);
    await app.run.wait(const Duration(seconds: 2));
    return app;
  }

  ProviderContainer get container =>
      ProviderScope.containerOf(tester.element(find.byType(Navigator).first));

  PlaybackState get playback => container.read(playbackProvider)!;

  final waitingText = find.text('沒有網路，恢復後會接著播。');

  Future<void> until(
    bool Function() condition,
    String what, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await run.wait(const Duration(milliseconds: 100));
    }
    expect(condition(), isTrue, reason: '$what: $playback');
  }

  Future<void> sounding() async {
    await until(() => playback.status == PlaybackStatus.playing, 'playing');
    final from = playback.position;
    await until(
      () => playback.position > from + const Duration(milliseconds: 500),
      'the position moves',
    );
  }

  /// 斷網，等手上的播完；回傳停住的位置。
  Future<Duration> runDry([Outage how = Outage.refused]) async {
    world.disconnect(how);
    await until(
      () => playback.status == PlaybackStatus.waitingForNetwork,
      'waiting',
    );
    await run.wait(const Duration(milliseconds: 500)); // 提示出現。
    return playback.position;
  }

  /// 網路回來，5 秒內從 [at] 接著播；印出花了多久。
  Future<void> backWithin5s(Duration at, String what) async {
    final watch = Stopwatch()..start();
    world.reconnect();
    await until(
      () => playback.status == PlaybackStatus.playing,
      what,
      timeout: const Duration(seconds: 5),
    );
    say(
      '$what: sound ${watch.elapsedMilliseconds} ms after the network came '
      'back, at ${playback.position} (stopped at $at)',
    );
    expect(
      (playback.position - at).abs(),
      lessThan(const Duration(seconds: 2)),
    );
    await sounding();
  }

  void say(String line) {
    // ignore: avoid_print -- 量到的數字留在實跑的輸出裡。
    print('[real run] $line');
  }
}

class _Source implements HttpClientAdapter {
  _Source(this.world);
  final World world;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    final reply = await world.send(options.uri, const {});
    return ResponseBody(
      Stream.value(utf8.encode(reply.body)),
      reply.status,
      headers: {
        for (final e in reply.headers.entries) e.key: [e.value],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
