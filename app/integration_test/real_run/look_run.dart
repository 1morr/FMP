import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/search/search.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/search/search_query.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/shell.dart';
import 'driver.dart';

/// 每一頁的樣子（docs/WORKFLOW.md〈看畫面的清單〉）：不聯網，榜、搜尋結果、
/// 播放與封面是假的（長短不一的標題、有顏色的封面），佇列是真的規則。macOS
/// 截 2560×1440、1280×800、720×560 與手機寬 390×844（螢幕放不下時系統給多大
/// 就截多大），手機截自己的大小；深淺
/// 色各一次。每個大小依序是首頁（正在播）、滑過一列、臨時播放、載入中、搜尋、
/// 設定、音樂庫、播放頁與它的 ⋮，1280×800 另截打開與收起播放頁的中途：
///
///     dart run tool/real_run.dart -d macos --out build/real_run-look integration_test/real_run/look_run.dart
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('every page at every size, dark and light', (tester) async {
    final run = RealRun.attach(tester);
    final logDir = Directory.systemTemp.createTempSync('fmp_look_');
    final log = (await tester.runAsync(
      () => Log.open(logDir, minimumLevel: LogLevel.info),
    ))!;
    final host = PluginHost(
      bundles: (await tester.runAsync(() => loadBundledPlugins(rootBundle)))!,
      log: log,
    );
    final covers = [
      for (var i = 0; i < 8; i++) (await tester.runAsync(() => _cover(i)))!,
    ];
    final charts = _StaticCharts();
    final search = _StaticSearch();
    final playback = _StillPlayback();
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          logProvider.overrideWithValue(log),
          pluginHostProvider.overrideWith((_) => host),
          chartsProvider.overrideWith(() => charts),
          searchProvider.overrideWith(() => search),
          playbackProvider.overrideWith(() => playback),
          coverImageLoaderProvider.overrideWithValue(
            (url) => MemoryImage(covers[int.parse(url) % covers.length]),
          ),
        ],
      ),
    );
    await run.waitFor(find.byType(HomePage));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Navigator).first),
    );
    final manifest = (await container.read(pluginHostProvider.future))
        .plugins
        .first
        .manifest;
    Track track(int i) => Track(
      ref: TrackRef(pluginId: manifest.id, trackId: 'look$i'),
      title: _titles[i % _titles.length],
      author: _authors[i % _authors.length],
      duration: Duration(seconds: i % 7 == 6 ? 51234 : 170 + 23 * i),
      playCount: 8000 + 91234 * i,
      partCount: i % 6 == 4 ? 12 : null,
      coverUrl: '$i',
      url: 'https://example.com/$i',
    );
    charts.show(
      ChartsState(
        charts: [
          SourceChart(
            manifest: manifest,
            declaration: manifest.charts.first,
            chart: Chart(
              tracks: [for (var i = 0; i < 20; i++) track(i)],
              fetchedAt: DateTime.now(),
            ),
          ),
        ],
      ),
    );
    final queue = container.read(queueProvider.notifier);
    await queue.add([for (var i = 20; i < 60; i++) track(i)]);
    await queue.playAt(3);
    playback.stay(PlaybackStatus.playing, const Duration(minutes: 1));

    Future<void> brightness(Brightness value) async {
      binding.platformDispatcher.platformBrightnessTestValue = value;
      await run.wait(const Duration(milliseconds: 500));
    }

    final playerOpens = find.byWidgetPredicate(
      (w) =>
          w.key == const Key('mini-player') ||
          w.key == const Key('transport-open'),
    );

    Future<void> pages(String size, {required bool mouse}) async {
      await openDestination(tester, Destination.home);
      await run.step('$size-home');
      if (mouse) {
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: Offset.zero);
        await pointer.moveTo(
          tester.getCenter(find.byType(TrackRow).hitTestable().at(1)),
        );
        await run.step('$size-hover');
        await pointer.removePointer();
      }
      // 臨時播放榜上第 3 首：還在載入，再出聲。
      await tester.tap(find.byType(TrackRow).hitTestable().at(2));
      playback.stay(PlaybackStatus.loading, Duration.zero);
      await openQueue(tester);
      await run.step('$size-temporary-loading');
      playback.stay(PlaybackStatus.playing, const Duration(seconds: 42));
      await run.step('$size-temporary');
      await closeQueue(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await run.wait(const Duration(seconds: 1));
      await queue.next();
      playback.stay(PlaybackStatus.playing, const Duration(minutes: 1));

      await openSearch(tester);
      search.show(
        SearchState(
          query: '夜',
          sources: [
            SourceResults(
              manifest: manifest,
              isEnd: true,
              pages: [
                [for (var i = 0; i < 20; i++) track(i)],
              ],
            ),
          ],
        ),
      );
      container.read(searchQueryProvider).text = '夜';
      await run.step('$size-search');
      search.show(null);
      container.read(searchQueryProvider).text = '';
      await openDestination(tester, Destination.settings);
      await run.step('$size-settings');
      await openDestination(tester, Destination.library);
      await run.step('$size-library');
      await tester.tap(playerOpens.hitTestable().first, warnIfMissed: false);
      await run.waitFor(find.byType(PlayerPage));
      await run.wait(const Duration(seconds: 1));
      await run.step('$size-player');
      await tester.tap(find.byKey(const Key('player-more')));
      await run.step('$size-player-menu');
      expect(find.text(t.queue.remove), findsOneWidget);
      Navigator.of(
        tester.element(find.text(t.queue.remove)),
        rootNavigator: true,
      ).pop();
      await run.wait(const Duration(seconds: 1));
      await tester.tap(find.byKey(const Key('player-collapse')));
      await run.wait(const Duration(seconds: 1));
    }

    Future<void> both(String size, {required bool mouse}) async {
      for (final value in [Brightness.dark, Brightness.light]) {
        await brightness(value);
        await pages('$size-${value.name}', mouse: mouse);
      }
      await brightness(Brightness.dark);
    }

    if (defaultTargetPlatform == TargetPlatform.macOS) {
      for (final (size, mouse) in [
        ('1280x800', true),
        ('720x560', true),
        ('390x844', false),
        ('2560x1440', true),
      ]) {
        await run.system('resize-$size', 'resize', [size]);
        await run.wait(const Duration(seconds: 1));
        await both(size, mouse: mouse);
      }
      await run.system('resize-back', 'resize', ['1280x800']);
      await run.wait(const Duration(seconds: 1));
      await openDestination(tester, Destination.home);
      await run.slowly(
        'player-opening',
        () => tester.tap(playerOpens.first, warnIfMissed: false),
        after: const Duration(milliseconds: 600),
      );
      await run.slowly(
        'player-closing',
        () => tester.tap(find.byKey(const Key('player-collapse'))),
        after: const Duration(milliseconds: 600),
      );
      // 常駐面板只有寬級才有；螢幕小的 Mac 給不了 1280 寬。
      final wide =
          FormFactor.of(tester.element(find.byType(HomePage))).widthClass ==
          WidthClass.wide;
      expect(find.byType(UpNext), wide ? findsOneWidget : findsNothing);
    } else {
      await both('phone', mouse: false);
    }

    binding.platformDispatcher.clearPlatformBrightnessTestValue();
    await tester.runAsync(() async {
      await host.close();
      await log.close();
    });
    logDir.deleteSync(recursive: true);
  });
}

const _titles = [
  '晚安，末班車',
  '【中文翻唱】群青の街｜一個人在凌晨三點的錄音室把整首歌重新唱了一遍，附完整歌詞與分軌',
  '海岸線',
  '【鋼琴】千年之後 即興改編',
  'Night Train to Nowhere (Extended Live Session at the Riverside, Remastered)',
  '【合唱】春風十里 十人版',
  '工作時從頭放到尾的十四小時雨聲與鋼琴',
];
const _authors = ['河堤貓', '栗子Kuri', '許晴川', '琴鍵上的鯨', 'The Long Name Orchestra'];

/// 有顏色的正方形封面：玻璃底下與播放頁的背景才看得出來。
Future<Uint8List> _cover(int i) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final hue = (i * 47.0 + 20) % 360;
  Color color(double turn, double light) =>
      HSLColor.fromAHSL(1, (hue + turn) % 360, .55, light).toColor();
  canvas
    ..drawRect(
      const Rect.fromLTWH(0, 0, 400, 400),
      Paint()..color = color(0, .42),
    )
    ..drawCircle(const Offset(290, 130), 110, Paint()..color = color(40, .68))
    ..drawRect(
      const Rect.fromLTWH(0, 280, 400, 120),
      Paint()..color = color(200, .3),
    );
  final image = await recorder.endRecording().toImage(400, 400);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

class _StaticCharts extends Charts {
  @override
  ChartsState build() => const ChartsState(starting: true);

  void show(ChartsState value) => state = value;

  @override
  Future<void> refreshStale() async {}

  @override
  Future<void> refresh({ChartRef? only, Set<String>? sources}) async {}
}

class _StaticSearch extends Search {
  @override
  SearchState? build() => null;

  void show(SearchState? value) => state = value;

  @override
  Future<void> search(String query) async {}

  @override
  void loadMore({String? only}) {}
}

/// 不出聲的播放：播哪首照佇列，狀態與位置由情境定。
class _StillPlayback extends Playback {
  @override
  PlaybackState? build() => null;

  void stay(PlaybackStatus status, Duration position) => state = PlaybackState(
    track: state!.track,
    status: status,
    position: position,
    duration: state!.track.duration,
  );

  @override
  Future<void> play(
    Track track, {
    Duration from = Duration.zero,
    Object? item,
  }) async => state = PlaybackState(
    track: track,
    status: PlaybackStatus.playing,
    position: from,
    duration: track.duration,
  );

  @override
  Future<void> playPause() async {}

  @override
  Future<void> stop() async => state = null;

  @override
  void preloadNext(Track? track) {}
}
