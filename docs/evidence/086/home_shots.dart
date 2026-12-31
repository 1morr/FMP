import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁畫成圖（票 086）：不開 App、不連線，封面與歌名都是假的。字型是 macOS 內建的，
/// 玻璃沒有著色器，只看版面。在 `app/`：
///
///     OUT=<暫存目錄> flutter test ../docs/evidence/086/home_shots.dart
void main() {
  final out = Platform.environment['OUT']!;
  final covers = <String, Uint8List>{};
  late List<PluginManifest> manifests;

  setUpAll(() async {
    // 紅綠燈的位置是原生的那一邊擺的，這裡沒有。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('fmp/window'),
          (_) async => null,
        );
    Future<void> font(String family, String path) async {
      final bytes = File(path).readAsBytesSync();
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }

    for (final family in [
      '.AppleSystemUIFont',
      'Roboto',
      'CupertinoSystemText',
      '.SF UI Text',
      '.SF UI Display',
    ]) {
      await font(family, '/System/Library/Fonts/Hiragino Sans GB.ttc');
    }
    manifests = [
      for (final id in ['bilibili', 'youtube', 'netease'])
        PluginManifest.parse(
          File('plugins/$id/manifest.json').readAsStringSync(),
        ),
    ];
    for (var i = 0; i < 8; i++) {
      covers['$i'] = await _cover(i);
    }
  });

  const titles = [
    '【年度現場】把整個城市的燈光都唱進一首歌裡，最後一次完整版',
    'Glass Harbor',
    '海岸線',
    '【鋼琴】千年之後 即興改編 — Live at the Hollow Hall, Second Night (Official Video)',
    '霧中燈塔',
    'ネオンの海',
    '第一次錄音，請多指教！',
  ];
  Track track(String plugin, int i, {TrackAccess? access}) => Track(
    access: access,
    ref: TrackRef(pluginId: plugin, trackId: 'x$i'),
    title: titles[i % titles.length],
    author: ['河堤貓', 'Mira Ochoa', '一個名字特別長的頻道官方帳號 Official'][i % 3],
    duration: Duration(seconds: 180 + 37 * i),
    coverUrl: 'https://example.com/${i % 8}',
  );

  Future<void> shoot(
    WidgetTester tester,
    String name,
    Size size, {
    required bool dark,
    String? source,
    AppError? error,
    String? down,
    bool loaded = true,
    String? open,
    Duration? midway,
  }) async {
    LocaleSettings.setLocaleSync(AppLocale.zhTw);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = dark
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final now = DateTime(2026);
    final queue = Queue.empty
        .add([for (var i = 0; i < 12; i++) track('netease', i)])
        .jumpTo(1);
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          chartsProvider.overrideWith(
            () => _Charts([
              for (var i = 0; i < 3; i++)
                for (final (k, m) in manifests.indexed)
                  if (i < m.charts.length)
                    SourceChart(
                      manifest: m,
                      declaration: m.charts[i],
                      error: m.id == down ? const NetworkError() : error,
                      chart: !loaded
                          ? null
                          : Chart(
                              tracks: [
                                for (var n = 0; n < 100; n++)
                                  track(
                                    m.id,
                                    n + 2 * k + i,
                                    access: m.id == 'netease' && n % 5 > 0
                                        ? TrackAccess.values[n % 3]
                                        : null,
                                  ),
                              ],
                              fetchedAt: now.subtract(
                                const Duration(minutes: 12),
                              ),
                            ),
                    ),
            ]),
          ),
          recommendationsProvider.overrideWith(
            () => _Recommended([
              if (loaded)
                for (final (k, m) in manifests.skip(1).indexed)
                  SourceRecommendations(
                    manifest: m,
                    recommended: RecommendedPlaylists(
                      fetchedAt: now,
                      playlists: [
                        for (var i = 0; i < 12; i++)
                          RemotePlaylist(
                            ref: RemotePlaylistRef(
                              pluginId: m.id,
                              playlistId: '$i',
                            ),
                            title: titles[(i + k) % titles.length],
                            coverUrl: 'https://example.com/${(i + 3 * k) % 8}',
                            trackCount: 40 + 7 * i,
                          ),
                      ],
                    ),
                  ),
            ]),
          ),
          for (final m in manifests)
            pluginManifestProvider(m.id).overrideWithValue(m),
          chartsClockProvider.overrideWithValue(() => now),
          savedPlayHistoryProvider.overrideWithValue([
            for (var i = 0; i < 30; i++) track(manifests[i % 3].id, i),
          ]),
          if (source != null)
            savedSettingsProvider.overrideWithValue({'home.source': source}),
          queueProvider.overrideWith(() => _Queue(queue)),
          playbackProvider.overrideWith(
            () => _Playback(
              PlaybackState(
                track: queue.current!.track,
                status: PlaybackStatus.paused,
                position: const Duration(seconds: 70),
                duration: queue.current!.track.duration,
              ),
            ),
          ),
          coverImageLoaderProvider.overrideWithValue(
            (url) => MemoryImage(covers[url.split('/').last]!),
          ),
        ],
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
    if (open != null) {
      await tester.tap(find.text(open).first);
      await tester.pump();
      await tester.pump();
      if (midway != null) {
        await tester.pump(midway);
      } else {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump(const Duration(milliseconds: 200));
        }
      }
    }
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & size);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
    await tester.pumpWidget(const SizedBox());
  }

  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  for (final dark in [true, false]) {
    final theme = dark ? 'dark' : 'light';
    for (final size in const [
      Size(2560, 1440),
      Size(1440, 900),
      Size(1280, 800),
      Size(720, 900),
    ]) {
      testWidgets('${size.width} $theme', (tester) async {
        await shoot(tester, '${size.width.toInt()}-$theme', size, dark: dark);
      }, variant: mac);
    }
    testWidgets('phone $theme', (tester) async {
      await shoot(tester, '390-$theme', const Size(390, 1500), dark: dark);
    }, variant: ios);
  }
  for (final (name, open) in [('chart', '網易雲熱歌榜'), ('today', '今日熱門')]) {
    for (final size in const [
      Size(2560, 1440),
      Size(1440, 900),
      Size(720, 900),
    ]) {
      testWidgets('$name ${size.width}', (tester) async {
        await shoot(
          tester,
          '$name-${size.width.toInt()}',
          size,
          dark: size.width != 720,
          open: open,
        );
      }, variant: mac);
    }
    testWidgets('$name phone', (tester) async {
      await shoot(
        tester,
        '$name-390',
        const Size(390, 844),
        dark: true,
        open: open,
      );
    }, variant: ios);
  }
  for (final ms in [80, 160, 260]) {
    testWidgets('opening at $ms', (tester) async {
      await shoot(
        tester,
        'open-$ms',
        const Size(1280, 800),
        dark: true,
        open: '網易雲熱歌榜',
        midway: Duration(milliseconds: ms),
      );
    }, variant: mac);
  }
  testWidgets('one source', (tester) async {
    await shoot(
      tester,
      '1280-youtube',
      const Size(1280, 800),
      dark: true,
      source: 'youtube',
    );
  }, variant: mac);
  testWidgets('offline', (tester) async {
    await shoot(
      tester,
      '1280-offline',
      const Size(1280, 800),
      dark: false,
      error: const NetworkError(),
    );
  }, variant: mac);
  testWidgets('one source down', (tester) async {
    await shoot(
      tester,
      '1280-youtube-down',
      const Size(1280, 800),
      dark: true,
      down: 'youtube',
    );
  }, variant: mac);
  testWidgets('one source down on a phone', (tester) async {
    await shoot(
      tester,
      '390-youtube-down',
      const Size(390, 1500),
      dark: false,
      down: 'youtube',
    );
  }, variant: ios);
  testWidgets('failed', (tester) async {
    await shoot(
      tester,
      '390-failed',
      const Size(390, 844),
      dark: true,
      error: const RateLimited(),
      loaded: false,
    );
  }, variant: ios);
}

Future<Uint8List> _cover(int i) async {
  const size = 160.0;
  final recorder = ui.PictureRecorder();
  final hue = i * 47.0 % 260;
  Canvas(recorder)
    ..drawRect(
      const Rect.fromLTWH(0, 0, size, size),
      Paint()..color = HSLColor.fromAHSL(1, hue, .45, .35).toColor(),
    )
    ..drawCircle(
      const Offset(70, 72),
      52,
      Paint()
        ..color = HSLColor.fromAHSL(1, (hue + 90) % 260, .6, .65).toColor(),
    );
  final image = await recorder.endRecording().toImage(160, 160);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

class _Charts extends Charts {
  _Charts(this._charts);

  final List<SourceChart> _charts;

  @override
  ChartsState build() => ChartsState(charts: _charts);

  @override
  Future<void> refreshStale() async {}
}

class _Recommended extends Recommendations {
  _Recommended(this._sources);

  final List<SourceRecommendations> _sources;

  @override
  RecommendationsState build() => RecommendationsState(sources: _sources);

  @override
  Future<void> refreshStale() async {}
}

class _Queue extends QueueController {
  _Queue(this._queue);

  final Queue _queue;

  @override
  Queue build() => _queue;
}

class _Playback extends Playback {
  _Playback(this._state);

  final PlaybackState _state;

  @override
  PlaybackState? build() => _state;

  @override
  void preloadNext(Track? track) {}
}
