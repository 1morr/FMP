import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/now_playing/mini_player.dart';
import 'package:fmp/ui/now_playing/transport_bar.dart';
import 'package:material_ui/material_ui.dart';

/// 淺色主題的玻璃底下變暗時會翻成深玻璃（根目錄 `DESIGN.md` 6.2），裡面的字
/// 要跟著變白。字色在 `Glass` 外面取的話，會留在主題的深色字，疊在深玻璃上
/// 看不見。
void main() {
  const track = Track(
    ref: TrackRef(pluginId: 'demo', trackId: 't1'),
    title: '晴天',
    author: '某 UP 主',
    duration: Duration(minutes: 4),
  );
  const state = PlaybackState(
    track: track,
    status: PlaybackStatus.playing,
    position: Duration(seconds: 96),
    duration: Duration(minutes: 4),
  );
  const white = Color(0xFFFFFFFF);

  setUp(() => LocaleSettings.setLocaleSync(AppLocale.zhTw));
  tearDown(
    () => LocaleSettings.setLocaleSync(AppLocaleUtils.instance.baseLocale),
  );

  /// 淺色主題，[glass] 放在 [backdrop] 前面，等玻璃讀到底下的亮度並翻完。
  Future<void> pumpOver(
    WidgetTester tester,
    Widget glass, {
    required Color backdrop,
    Future<void> Function()? then,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playbackProvider.overrideWith(() => _FixedPlayback(state)),
          queueProvider.overrideWith(
            () => _FixedQueue(Queue.empty.add([track])),
          ),
        ],
        child: TranslationProvider(
          child: MaterialApp(
            theme: buildTheme(
              brightness: Brightness.light,
              density: Density.pointer,
            ),
            home: Scaffold(
              body: GlassStage(
                background: ColoredBox(
                  color: backdrop,
                  child: const SizedBox.expand(),
                ),
                child: Center(child: SizedBox(width: 700, child: glass)),
              ),
            ),
          ),
        ),
      ),
    );
    await then?.call();
    // 讀亮度要真的把底下畫成圖（引擎的非同步工作），所以每一輪都放真的時間。
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 130));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  Color inkOf(WidgetTester tester, Finder text) =>
      tester.widget<Text>(text).style!.color!;

  final title = find.text('晴天');
  final bubble = find.descendant(
    of: find.byKey(const Key('transport-seek-time')),
    matching: find.byType(Text),
  );

  for (final (name, backdrop, dark) in [
    ('dark', const Color(0xFF000000), true),
    ('light', const Color(0xFFFFFFFF), false),
  ]) {
    testWidgets('over a $name backdrop the bar and its time bubble use '
        '${dark ? 'white' : 'dark'} text in the light theme', (tester) async {
      await pumpOver(
        tester,
        TransportBar(
          state: state,
          touch: false,
          queueShown: false,
          onQueue: () {},
        ),
        backdrop: backdrop,
        then: () async {
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          final bar = tester.getRect(find.byKey(const Key('transport-seek')));
          await mouse.moveTo(Offset(bar.left + bar.width * .8, bar.center.dy));
          await tester.pump();
        },
      );
      final ink = dark
          ? white
          : tester.element(find.byType(TransportBar)).fmpColors.glassInk;
      expect(inkOf(tester, title), ink);
      expect(inkOf(tester, bubble), ink);
    });

    testWidgets('over a $name backdrop the mini player uses '
        '${dark ? 'white' : 'dark'} text in the light theme', (tester) async {
      await pumpOver(
        tester,
        const MiniPlayer(state: state),
        backdrop: backdrop,
      );
      expect(
        inkOf(tester, title),
        dark
            ? white
            : tester.element(find.byType(MiniPlayer)).fmpColors.glassInk,
      );
    });
  }
}

class _FixedPlayback extends Playback {
  _FixedPlayback(this._state);

  final PlaybackState _state;

  @override
  PlaybackState? build() => _state;

  @override
  void preloadNext(Track? track) {}
}

class _FixedQueue extends QueueController {
  _FixedQueue(this._queue);

  final Queue _queue;

  @override
  Queue build() => _queue;
}
