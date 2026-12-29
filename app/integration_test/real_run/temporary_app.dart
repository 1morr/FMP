import 'package:flutter/services.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/settings/settings_page.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/audio_backend_lifecycle.dart';
import 'package:fmp/app/i18n/language.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/storage.dart';
import 'package:fmp/app/storage_notice.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/platform/app_data_directory.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/platform/database_file.dart';
import 'package:fmp/platform/log_directory.dart';
import 'package:fmp/platform/orientation.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/fake_http.dart';
import '../../test/support/local_audio_server.dart';
import '../../test/support/scratch_data.dart';
import '../../test/support/shell.dart';
import 'driver.dart';

/// 票 074 的幾個情境共用：照 `main` 組出 App（真的資料庫、真的音訊後端），
/// 只有插件的請求換成假的回應、串流指向本機的假 CDN，不連音源。資料放在
/// `FMP_SCRATCH_DATA` 的隔離目錄，`fresh: false` 接著上一個情境的資料開，
/// 每個情境是一個新的行程，就是重開 App。
class TemporaryApp {
  TemporaryApp._(this.run, this.requested);

  final RealRun run;

  /// 假 CDN 收過的請求（`cid=…`），看有沒有預載。
  final List<String> requested;

  WidgetTester get tester => run.tester;

  static const songs = ['甲歌', '乙歌', '丙歌', '試聽歌'];
  static const group = '分 P 合集';

  static String bvid(int i) => 'BV1it411c7m${'ABCXG'[i]}';

  /// [beforeOpen] 在開資料庫前動手（塞舊資料）。[audio] 換掉無聲的檔（200 秒的
  /// WAV）；[refuse] 對某個網址回真就一律 403，那首播不了。
  static Future<TemporaryApp> open(
    WidgetTester tester, {
    required bool fresh,
    Future<void> Function()? beforeOpen,
    Uint8List? audio,
    bool Function(Uri url)? refuse,
  }) async {
    await useScratchData(
      fresh: fresh,
      howToRun: 'Run this with `dart run tool/real_run.dart`.',
    );
    final requested = <String>[];
    final server = (await tester.runAsync(
      () => LocalAudioServer.start(
        length: const Duration(seconds: 200),
        body: audio,
        refuse: (url) {
          requested.add(url.query);
          return refuse?.call(url) ?? false;
        },
      ),
    ))!;

    await lockPhoneToPortrait();
    final data = await appDataDirectory();
    final log = (await tester.runAsync(
      () => Log.open(logDirectory(data), minimumLevel: LogLevel.debug),
    ))!;
    await beforeOpen?.call();
    final storage = (await tester.runAsync(
      () async => openStorage(await databaseFile(data), log),
    ))!;
    LanguageSetting.applySaved(storage.settings);
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    final host = PluginHost(
      bundles: await loadBundledPlugins(rootBundle),
      log: log,
      httpAdapter: _source(server),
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
          audioBackendOverride(() => createAudioBackend(log)),
        ],
      ),
    );
    final app = TemporaryApp._(RealRun.attach(tester), requested);
    await app.run.wait(const Duration(seconds: 2));
    return app;
  }

  ProviderContainer get container =>
      ProviderScope.containerOf(tester.element(find.byType(Navigator).first));

  PlaybackState? get playback => container.read(playbackProvider);

  /// 「接下來」由第一首起的曲名（臨時播放時含佇列的目前那首）。
  List<String> get upNext {
    final queue = container.read(queueProvider);
    final temporary = container.read(temporaryPlayProvider) != null;
    final from = (queue.currentIndex ?? 0) + (temporary ? 0 : 1);
    return [for (final e in queue.entries.skip(from)) e.track.title];
  }

  Future<void> waitUntil(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 30),
    String reason = '',
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await run.wait(const Duration(milliseconds: 100));
    }
    expect(condition(), isTrue, reason: '$reason: $playback $upNext');
  }

  Future<void> playing(String title) => waitUntil(
    () =>
        playback?.track.title == title &&
        playback?.status == PlaybackStatus.playing,
    reason: 'playing $title',
  );

  Future<void> seek(Duration position) async {
    await tester.runAsync(
      () => container.read(playbackProvider.notifier).seek(position),
    );
    await waitUntil(
      () => playback!.position >= position,
      reason: 'seeked to $position',
    );
  }

  Future<void> search([String keyword = '歌']) async {
    await openSearch(tester);
    await tester.enterText(find.byType(TextField), keyword);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await run.waitFor(
      find.byWidgetPredicate((w) => w.key is ValueKey<TrackRef>),
    );
  }

  /// 搜尋結果第 [index] 首從選單加入佇列。
  Future<void> addToQueue(int index) async {
    await tester.tap(find.byTooltip(t.queue.more).at(index));
    await run.waitFor(find.text(t.queue.actions.addToQueue));
    // 手機的選單從底部滑上來、收下去，停穩了才點得到。
    await run.wait(const Duration(seconds: 1));
    await tester.tap(find.text(t.queue.actions.addToQueue));
    await run.wait(const Duration(seconds: 1));
  }

  /// 佇列裡曲名是 [title] 的那一列。
  Finder row(String title) => find.ancestor(
    of: find.descendant(of: find.byType(UpNext), matching: find.text(title)),
    matching: find.byType(TrackRow),
  );

  /// 佇列裡清空，搜尋結果的前三首加進去，第一首播到 1:42，再臨時播放試聽
  /// 歌，打開佇列。
  Future<void> interrupt() async {
    await tester.runAsync(() => container.read(queueProvider.notifier).clear());
    await run.wait(const Duration(seconds: 1));
    await hideQueue();
    await search();
    for (final i in [0, 1, 2]) {
      await addToQueue(i);
    }
    await playing(songs[0]);
    await seek(const Duration(seconds: 102));
    await playSearchResult(tester, searchResultAt(3));
    await playing(songs[3]);
    await openQueue(tester);
    await run.wait(const Duration(seconds: 1));
  }

  /// 正在播的播到結尾，等 [next] 從頭出聲。
  Future<void> finishInto(String next) async {
    await tester.runAsync(
      () => container
          .read(playbackProvider.notifier)
          .seek(const Duration(seconds: 197)),
    );
    await playing(next);
    expect(playback!.position, lessThan(const Duration(seconds: 8)));
  }

  /// 把佇列裡的 [title] 往下（負的往上）拖 [rows] 列：手機按住整列，桌面拖
  /// 滑過出現的把手。放下後每一格都停在同一個地方。
  Future<void> drag(String title, double rows) async {
    final touch = find
        .byKey(const Key('player-collapse'))
        .evaluate()
        .isNotEmpty;
    final height = tester.getSize(row(title)).height;
    final gesture = await tester.createGesture(
      kind: touch ? PointerDeviceKind.touch : PointerDeviceKind.mouse,
    );
    if (touch) {
      await gesture.down(tester.getCenter(row(title)));
    } else {
      await gesture.addPointer(location: tester.getCenter(row(title)));
      await gesture.moveTo(tester.getCenter(row(title)));
      await run.wait(const Duration(milliseconds: 300));
      final handle = tester.getCenter(
        find.byKey(const Key('queue-drag-handle')),
      );
      await gesture.moveTo(handle);
      await gesture.down(handle);
    }
    await run.wait(const Duration(milliseconds: 700));
    for (var i = 0; i < 12; i++) {
      await gesture.moveBy(Offset(0, rows * height / 12));
      await run.wait(const Duration(milliseconds: 40));
    }
    await run.wait(const Duration(milliseconds: 500));
    await gesture.up();
    if (!touch) await gesture.removePointer();
    // 放下的動畫走完之後，位置不再變：閃的話會在這裡看到換列。
    await run.wait(const Duration(milliseconds: 400));
    final landed = tester.getTopLeft(row(title)).dy;
    for (var i = 0; i < 10; i++) {
      await run.wait(const Duration(milliseconds: 50));
      expect(tester.getTopLeft(row(title)).dy, closeTo(landed, 1));
    }
  }

  /// 收起佇列：手機收起播放頁，中寬度的浮層按 Esc（開著時點別處只會關掉它）。
  Future<void> hideQueue() async {
    if (find.byKey(const Key('player-collapse')).evaluate().isNotEmpty) {
      await closeQueue(tester);
    } else if (find.byType(UpNext).hitTestable().evaluate().isNotEmpty) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await run.wait(const Duration(seconds: 1));
    }
  }

  /// 切到設定頁，回傳讀回的文字。
  Future<List<String>> openSettings(String name) async {
    await hideQueue();
    await openDestination(tester, Destination.settings);
    await run.wait(const Duration(seconds: 1));
    // 捲到底：「播放」原本在最後。
    await tester.drag(find.byType(SettingsPage), const Offset(0, -2000));
    await run.wait(const Duration(seconds: 1));
    final lines = await run.step(name);
    expect(lines, contains(t.settings.glass));
    return lines;
  }

  /// 等排著的寫入做完（App 之後被關掉）。
  Future<void> saved() async {
    await tester.runAsync(() => container.read(queueSaverProvider)!.idle);
  }

  static FakeHttp _source(LocalAudioServer server) {
    Map<String, Object?> ok(Object? data) => {
      'code': 0,
      'message': '0',
      'data': data,
    };
    const titles = [...songs, group];
    int indexOf(String? id) =>
        [for (var i = 0; i < titles.length; i++) bvid(i)].indexOf(id!);
    return FakeHttp(
      (request) => switch (request.uri.path) {
        // 搜「合集」只有分 P 那支，它才在畫面上點得到。
        '/x/web-interface/search/type' => FakeResponse.json(
          ok({
            'numPages': 1,
            'result': [
              for (final (i, title) in titles.indexed)
                if (request.uri.queryParameters['keyword'] != '合集' ||
                    title == group)
                  {
                    'type': 'video',
                    'aid': i + 1,
                    'bvid': bvid(i),
                    'title': title,
                    'author': '測試作者',
                    'duration': '3:20',
                  },
            ],
          }),
        ),
        '/x/v3/fav/resource/infos' => FakeResponse.json(
          ok([
            for (final (i, title) in titles.indexed)
              {'bvid': bvid(i), 'page': title == group ? 2 : 1},
          ]),
        ),
        '/x/player/pagelist' => FakeResponse.json(
          ok(switch (indexOf(request.uri.queryParameters['bvid'])) {
            4 => [
              {'cid': 41, 'page': 1, 'part': '第一段', 'duration': 200},
              {'cid': 42, 'page': 2, 'part': '第二段', 'duration': 200},
            ],
            final i => [
              {
                'cid': i * 10 + 1,
                'page': 1,
                'part': titles[i],
                'duration': 200,
              },
            ],
          }),
        ),
        '/x/player/playurl' => FakeResponse.json(
          ok({
            'dash': {
              'audio': [
                {
                  'baseUrl': server
                      .url(query: 'cid=${request.uri.queryParameters['cid']}')
                      .toString(),
                  'bandwidth': 134695,
                  'codecs': 'mp4a.40.2',
                },
              ],
            },
          }),
        ),
        _ => const FakeResponse(404),
      },
    );
  }
}
