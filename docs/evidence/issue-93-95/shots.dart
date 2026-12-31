import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/app.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/temporary_play.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:material_ui/material_ui.dart';

/// 播放頁畫成圖（ISSUES 93–95）：不開 App、不連線，封面與歌名都是假的。字型是
/// macOS 內建的，玻璃沒有著色器，只看版面。改之前與之後用同一支。在 `app/`：
///
///     OUT=<暫存目錄> flutter test ../docs/evidence/issue-93-95/shots.dart
void main() {
  final out = Platform.environment['OUT']!;
  late Uint8List cover;

  setUpAll(() async {
    // 右上角的 debug 絲帶會蓋住佇列鈕。
    WidgetsApp.debugAllowBannerOverride = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('fmp/window'),
          (_) async => null,
        );
    final bytes = File('/System/Library/Fonts/Hiragino Sans GB.ttc')
        .readAsBytesSync();
    for (final family in [
      '.AppleSystemUIFont',
      'Roboto',
      'CupertinoSystemText',
      '.SF UI Text',
      '.SF UI Display',
    ]) {
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
    cover = await _cover();
  });

  Track track(int i) => Track(
    ref: TrackRef(pluginId: 'demo', trackId: 'x$i'),
    title: ['【年度現場】把整個城市的燈光都唱進一首歌裡，最後一次完整版', 'Glass Harbor', '海岸線'][i % 3],
    author: ['河堤貓', 'Mira Ochoa'][i % 2],
    duration: Duration(seconds: 180 + 37 * i),
    coverUrl: 'https://example.com/$i',
  );

  /// [kept] 時按過「＋」；[volume] 時滑鼠停在喇叭上，[midway] 是停了多久就截。
  Future<void> shoot(
    WidgetTester tester,
    String name,
    Size size, {
    required bool dark,
    String source = '網易雲音樂',
    bool kept = false,
    bool queueOn = true,
    bool volume = false,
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
    final playing = track(0);
    final manifest = PluginManifest.parse(
      File('plugins/netease/manifest.json')
          .readAsStringSync()
          .replaceFirst('"id": "netease"', '"id": "demo"')
          .replaceFirst('網易雲音樂', source)
          .replaceFirst('网易云音乐', source),
    );
    await tester.pumpWidget(
      buildRoot(
        overrides: [
          savedSettingsProvider.overrideWithValue({'playback.volume': '0.6'}),
          pluginManifestProvider('demo').overrideWithValue(manifest),
          queueProvider.overrideWith(
            () => _Queue(
              Queue.empty.add([for (var i = 1; i < 12; i++) track(i)]),
            ),
          ),
          temporaryPlayProvider.overrideWith(
            () => _Temporary(TemporaryPlay.start([playing])),
          ),
          playbackProvider.overrideWith(
            () => _Playback(
              PlaybackState(
                track: playing,
                status: PlaybackStatus.paused,
                position: const Duration(seconds: 70),
                duration: playing.duration,
              ),
            ),
          ),
          coverImageLoaderProvider.overrideWithValue((_) => MemoryImage(cover)),
        ],
      ),
    );
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await settle();
    await tester.tap(
      find.byKey(Key(size.width < 600 ? 'mini-player' : 'transport-open')),
    );
    await tester.pump();
    await settle();
    if (kept) {
      await tester.tap(find.byKey(const Key('keep-track')).last);
      await settle();
    }
    if (!queueOn) {
      await tester.tap(find.byKey(const Key('player-queue-toggle')));
      await tester.pump();
      await settle();
    }
    if (volume) {
      await tester.sendEventToBinding(
        TestPointer(
          9,
          PointerDeviceKind.mouse,
        ).hover(tester.getCenter(find.byKey(const Key('volume-button')).last)),
      );
      await tester.pump();
      midway != null ? await tester.pump(midway) : await settle();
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
      Size(1280, 800),
      Size(720, 560),
    ]) {
      final name = '${size.width.toInt()}-$theme';
      testWidgets(name, (tester) async {
        await shoot(tester, name, size, dark: dark, kept: true, volume: true);
      }, variant: mac);
      testWidgets('$name-rest', (tester) async {
        await shoot(tester, '$name-rest', size, dark: dark, queueOn: false);
      }, variant: mac);
    }
    for (final kept in [false, true]) {
      final name = '390-$theme-${kept ? 'kept' : 'plus'}';
      testWidgets(name, (tester) async {
        await shoot(tester, name, const Size(390, 844), dark: dark, kept: kept);
      }, variant: ios);
    }
  }
  // 最窄的雙欄，音源名稱很長。
  for (final volume in [false, true]) {
    final name = 'narrowest-long-${volume ? 'open' : 'rest'}';
    testWidgets(name, (tester) async {
      await shoot(
        tester,
        name,
        const Size(600, 560),
        dark: true,
        source: 'A Source With A Very Long Name',
        volume: volume,
      );
    }, variant: mac);
  }
  testWidgets('midway', (tester) async {
    await shoot(
      tester,
      'midway',
      const Size(1280, 800),
      dark: true,
      volume: true,
      midway: const Duration(milliseconds: 30),
    );
  }, variant: mac);
}

Future<Uint8List> _cover() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawRect(
      const Rect.fromLTWH(0, 0, 160, 160),
      Paint()..color = const Color(0xFF2F5D7C),
    )
    ..drawCircle(
      const Offset(70, 72),
      52,
      Paint()..color = const Color(0xFFD9A05B),
    );
  final image = await recorder.endRecording().toImage(160, 160);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

class _Queue extends QueueController {
  _Queue(this._queue);

  final Queue _queue;

  @override
  Queue build() => _queue;
}

class _Temporary extends TemporaryPlayHolder {
  _Temporary(this._value);

  final TemporaryPlay _value;

  @override
  TemporaryPlay? build() => _value;
}

class _Playback extends Playback {
  _Playback(this._state);

  final PlaybackState _state;

  @override
  PlaybackState? build() => _state;

  @override
  void preloadNext(Track? track) {}
}
