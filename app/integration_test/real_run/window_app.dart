import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/router.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// 票 071 錄視窗行為用的 App：真的畫面，資料都是假的（不聯網、不出聲、不碰資料庫），
/// 不經測試綁定，動畫照真的時間跑。環境變數 `FMP_PAGE=player` 時打開播放頁：
///
///     flutter build macos --profile -t integration_test/real_run/window_app.dart
///     FMP_PAGE=player "build/macos/Build/Products/Profile/FMP Dev.app/Contents/MacOS/FMP Dev"
Future<void> main() async {
  final (:navigator, container: _) = await openWindowApp();
  if (Platform.environment['FMP_PAGE'] == 'player') {
    await WidgetsBinding.instance.endOfFrame;
    if (navigator.mounted) unawaited(navigator.push(playerPath));
  }
}

/// 開這個 App、放好假資料；[status] 是播放的狀態。別的實跑 App（`scale_*_app.dart`）
/// 也從這裡開。
Future<({Element navigator, ProviderContainer container})> openWindowApp({
  PlaybackStatus status = PlaybackStatus.playing,
}) async {
  FmpBinding.ensureInitialized();
  final log = await Log.open(
    Directory.systemTemp.createTempSync('fmp_window_app_'),
    minimumLevel: LogLevel.info,
  );
  final host = PluginHost(
    bundles: await loadBundledPlugins(rootBundle),
    log: log,
  );
  final covers = <String, Uint8List>{};
  final charts = _FakeCharts();
  final playback = _FakePlayback();
  final queue = _FakeQueue();
  runApp(
    buildRoot(
      overrides: [
        logProvider.overrideWithValue(log),
        pluginHostProvider.overrideWith((_) => host),
        chartsProvider.overrideWith(() => charts),
        playbackProvider.overrideWith(() => playback),
        queueProvider.overrideWith(() => queue),
        coverImageLoaderProvider.overrideWithValue(
          (url) => MemoryImage(covers[url] ?? covers.values.first),
        ),
      ],
    ),
  );
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  final navigator = _navigator(WidgetsBinding.instance.rootElement!)!;
  final container = ProviderScope.containerOf(navigator);
  final manifest = (await container.read(pluginHostProvider.future)).plugins
      .firstWhere(
        (p) => p.manifest.capabilities.contains(PluginCapability.charts),
      )
      .manifest;
  final ranked = [for (var i = 0; i < 10; i++) _ranked(manifest.id, i)];
  final tracks = [for (var i = 0; i < 64; i++) _track(manifest.id, i)];
  for (final (i, track) in [...ranked, ...tracks].indexed) {
    final png = await _cover(track == tracks[5] ? -1 : i);
    covers[track.coverUrl!] = png;
    if (track.coverLargeUrl case final large?) covers[large] = png;
  }
  container
    ..read(chartsProvider)
    ..read(queueProvider)
    ..read(playbackProvider);
  charts.show(
    ChartsState(
      charts: [
        SourceChart(
          manifest: manifest,
          declaration: manifest.charts.first,
          chart: Chart(tracks: ranked, fetchedAt: DateTime.now()),
        ),
      ],
    ),
  );
  queue.show(Queue.empty.add(tracks).jumpTo(5).withRepeat(Repeat.all));
  playback.set(
    PlaybackState(
      track: tracks[5],
      status: status,
      position: const Duration(minutes: 1, seconds: 36),
      duration: tracks[5].duration,
    ),
  );
  return (navigator: navigator, container: container);
}

/// 最裡面的 [Navigator] 底下的元件，拿得到路由與 provider。
Element? _navigator(Element element) {
  Element? found;
  void visit(Element e) {
    if (e.widget is Overlay) found ??= e;
    if (found == null) e.visitChildren(visit);
  }

  visit(element);
  return found;
}

/// 稿的 B 站榜（`home.html` 的 `HM_RANK.bilibili`）。
Track _ranked(String plugin, int i) {
  const names = [
    ('【原創】晚安，末班車', '河堤貓', 232),
    ('【中文翻唱】群青の街', '栗子Kuri', 258),
    ('海岸線', '許晴川', 271),
    ('【鋼琴】千年之後 即興改編', '琴鍵上的鯨', 344),
    ('【初音未來】ネオンの海', 'ねこじゃらしP', 238),
    ('【合唱】春風十里 十人版', '青木社', 286),
    ('【吉他彈唱】山海之間', '阿葉', 245),
    ('霧中燈塔', '鹿野青', 310),
    ('【古箏】青花瓷 重編', '弦上小滿', 220),
    ('【翻唱】夜のむこう 女聲版', '栗子Kuri', 262),
  ];
  final (title, author, secs) = names[i];
  return Track(
    ref: TrackRef(pluginId: plugin, trackId: 'rank$i'),
    title: title,
    author: author,
    duration: Duration(seconds: secs),
    coverUrl: 'https://example.com/rank/$i',
    url: 'https://example.com/video/rank$i',
  );
}

/// 設計稿的曲目（`kit.js` 的 `FMP.tracks`）輪著用；第 6 首（index 5）是稿的
/// `PL_T`「星屑ランデブー」，第 7 首是「Glass Harbor」。
Track _track(String plugin, int i) {
  const names = [
    ('夜行列車', '鹿野青', 252),
    ('【中文翻唱】群青の街', '栗子Kuri', 258),
    ('海岸線', '許晴川', 271),
    ('不眠的城', '夏目透', 235),
    ('【初音未來】ネオンの海', 'ねこじゃらしP', 238),
    ('星屑ランデブー', '藍井ほたる', 249),
    ('Glass Harbor', 'Mira Ochoa', 224),
    ('霧中燈塔', '鹿野青', 310),
    ('Northbound (Live at Hollow Hall)', 'The Lanterns', 358),
    ('雨天的貓', '白芷', 201),
    ('【合唱】春風十里 十人版', '青木社', 286),
  ];
  final (title, author, secs) = names[i < names.length ? i : 6 + i % 5];
  return Track(
    ref: TrackRef(pluginId: plugin, trackId: 'demo$i'),
    title: title,
    author: author,
    duration: Duration(seconds: secs),
    coverUrl: 'https://example.com/cover/$i',
    coverLargeUrl: 'https://example.com/cover/$i/large',
    url: 'https://example.com/video/$i',
  );
}

/// 設計稿 `FMP.cover` 的配色（`PALETTES`）：底色、一個大圓、一個小圓。
/// [i] 是 -1 時用稿的 `PL_T` 那張（`#E0AFA0`、`#463F3A`、`#F4F3EE`）。
Future<Uint8List> _cover(int i) async {
  const palettes = [
    [0xFF1B1F3B, 0xFFF25F5C, 0xFFFFE066],
    [0xFF0B3D2E, 0xFF7BD389, 0xFFF2F7F2],
    [0xFFFFD6E0, 0xFF6D28D9, 0xFF1E1B4B],
    [0xFFF4A261, 0xFF264653, 0xFFE9C46A],
    [0xFF3A0CA3, 0xFFF72585, 0xFF4CC9F0],
    [0xFFF1FAEE, 0xFF457B9D, 0xFF1D3557],
    [0xFF0F172A, 0xFF38BDF8, 0xFFF0ABFC],
    [0xFFFAF3DD, 0xFF2A9D8F, 0xFFE76F51],
  ];
  final colors = i < 0
      ? const [0xFFE0AFA0, 0xFF463F3A, 0xFFF4F3EE]
      : palettes[i % palettes.length];
  const size = 400.0;
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawRect(
      const Rect.fromLTWH(0, 0, size, size),
      Paint()..color = Color(colors[0]),
    )
    ..drawCircle(
      const Offset(size * .42, size * .44),
      size * .36,
      Paint()..color = Color(colors[1]),
    )
    ..drawCircle(
      const Offset(size * .72, size * .74),
      size * .12,
      Paint()..color = Color(colors[2]),
    );
  final image = await recorder.endRecording().toImage(
    size.toInt(),
    size.toInt(),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

/// 畫面要求跳到哪裡過，依序記著。
final seeks = <Duration>[];

/// 狀態由情境直接換的播放：不碰音訊後端。
class _FakePlayback extends Playback {
  @override
  PlaybackState? build() => null;

  void set(PlaybackState value) => state = value;

  @override
  Future<void> playPause() async {}

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  void preloadNext(Track? track) {}
}

/// 佇列由情境直接給。
class _FakeQueue extends QueueController {
  @override
  Queue build() => Queue.empty;

  void show(Queue value) => state = value;

  @override
  void toggleShuffle() {}

  @override
  void cycleRepeat() {}
}

/// 排行榜的狀態由情境直接給：不抓榜。
class _FakeCharts extends Charts {
  @override
  ChartsState build() => const ChartsState();

  void show(ChartsState value) => state = value;

  @override
  Future<void> refreshStale() async {}

  @override
  Future<void> refresh({ChartRef? only, Set<String>? sources}) async {}
}
