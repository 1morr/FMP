// TEMPORARY, not committed: every real-run scenario in one build, picked by the
// environment variable ZZ, one app start each.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/platform/window_drag.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/ui/now_playing/transport_bar.dart';
import 'package:fmp/ui/shell/caption_buttons.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/shell.dart';
import 'real_run/driver.dart';
import 'real_run/field_tab_run.dart' as field_tab;
import 'real_run/home_run.dart' as home;
import 'real_run/keyboard_focus_run.dart' as keyboard;
import 'real_run/media_run.dart' as media;
import 'real_run/menu_key_run.dart' as menu_key;
import 'real_run/next_time_run.dart' as next_time;
import 'real_run/panel_run.dart' as panel;
import 'real_run/parts_run.dart' as parts;
import 'real_run/persist_run.dart' as persist;
import 'real_run/playback_core_run.dart' as core;
import 'real_run/player_run.dart' as player;
import 'real_run/refresh_run.dart' as refresh;
import 'real_run/restore_run.dart' as restore;
import 'real_run/search_page_run.dart' as search_page;
import 'real_run/settings_restore_run.dart' as settings_restore;
import 'real_run/settings_run.dart' as settings;
import 'real_run/temporary_run.dart' as temporary;
import 'real_run/track_info_run.dart' as track_info;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tearDownAll(() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  });
  final scenarios = <String, void Function()>{
    'persist': persist.main,
    'restore': restore.main,
    'refresh': refresh.main,
    'next_time': next_time.main,
    'media': media.main,
    'parts': parts.main,
    'field_tab': field_tab.main,
    'keyboard': keyboard.main,
    'temporary': temporary.main,
    'core': core.main,
    'settings': settings.main,
    'settings_restore': settings_restore.main,
    'home': home.main,
    'search_page': search_page.main,
    'track_info': track_info.main,
    'player': player.main,
    'panel': panel.main,
    'menu_key': menu_key.main,
    'mouse': _mouse,
    'ctrl': _ctrl,
  };
  scenarios[Platform.environment['ZZ']]!();
}

/// The mouse itself is moved by mouse.ps1; this side says where things are and
/// keeps a log of what the app did.
void _mouse() => testWidgets('a real mouse', (tester) async {
  final binding = IntegrationTestWidgetsFlutterBinding.instance;
  final run = await RealRun.launch(tester);
  await openSearch(tester);
  await tester.enterText(find.byType(TextField), 'lofi');
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await run.waitFor(find.byTooltip(t.queue.more));
  await playSearchResult(tester, searchResultAt(0));
  await run.waitForStatus(PlaybackStatus.playing);
  await run.wait(const Duration(seconds: 1));
  binding.shouldPropagateDevicePointerEvents = true;
  final container = ProviderScope.containerOf(
    tester.element(find.byType(Navigator).first),
  );
  List<double> ltrb(Rect r) => [r.left, r.top, r.right, r.bottom];
  final bar = tester.getRect(find.byType(TransportBar));
  final inBar = [
    for (final e
        in find
            .descendant(
              of: find.byType(TransportBar),
              matching: find.byType(ShellButton),
            )
            .evaluate())
      tester.getRect(find.byElementPredicate((x) => x == e)),
  ]..sort((a, b) => a.left.compareTo(b.left));
  File('C:/fmp-wt/mouse.json').writeAsStringSync(
    jsonEncode({
      'bar': ltrb(bar),
      'inBar': inBar.map(ltrb).toList(),
      'caption': [
        for (final e in find.byType(CaptionButton).evaluate())
          {
            'label': (e.widget as CaptionButton).label,
            'rect': ltrb(
              tester.getRect(find.byElementPredicate((x) => x == e)),
            ),
          },
      ],
      'drag': [
        for (final e in find.byType(WindowDragArea).evaluate())
          ltrb(tester.getRect(find.byElementPredicate((x) => x == e))),
      ],
    }),
  );
  final log = File('C:/fmp-wt/mouse-state.txt').openSync(mode: FileMode.write);
  final until = DateTime.now().add(const Duration(seconds: 200));
  while (DateTime.now().isBefore(until) &&
      !File('C:/fmp-wt/mouse.done').existsSync()) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 16)),
    );
    final s = container.read(playbackProvider)!;
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    log
      ..setPositionSync(0)
      ..truncateSync(0)
      ..writeStringSync(
        '${s.status.name} ${s.position.inMilliseconds}/'
        '${s.effectiveDuration?.inMilliseconds} '
        'view=${size.width.round()}x${size.height.round()}',
      )
      ..flushSync();
  }
});

/// Ctrl+click: once with a simulated Ctrl, once with a real one held down.
void _ctrl() => testWidgets('Ctrl+click picks several rows', (tester) async {
  final run = await RealRun.launch(tester);
  await openSearch(tester);
  await tester.enterText(find.byType(TextField), 'lofi');
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await run.waitFor(find.byTooltip(t.queue.more));
  await run.system('foreground', 'foreground');
  HardwareKeyboard.instance.addHandler((e) {
    // ignore: avoid_print
    print(
      'DIAG key ${e.runtimeType} ${e.logicalKey.debugName} '
      'synthesized=${e.synthesized}',
    );
    return false;
  });
  Future<bool> pick(String how) async {
    for (final i in [2, 3]) {
      // ignore: avoid_print
      print('DIAG $how ctrl=${HardwareKeyboard.instance.isControlPressed}');
      await tester.tap(searchResultAt(i), kind: PointerDeviceKind.mouse);
      await run.wait(const Duration(milliseconds: 300));
    }
    final both = find
        .text(t.search.selection.selected(count: 2))
        .evaluate()
        .isNotEmpty;
    // ignore: avoid_print
    print('DIAG $how selected two: $both');
    return both;
  }

  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await pick('simulated');
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  Future<void> real(int flags) => tester.runAsync(
    () => Process.run('powershell.exe', [
      '-NoProfile',
      '-Command',
      'Add-Type -Name K -Namespace N -MemberDefinition '
          "'[DllImport(\"user32.dll\")] public static extern void "
          "keybd_event(byte v, byte s, uint f, IntPtr e);'; "
          '[N.K]::keybd_event(0x11, 0x1D, $flags, [IntPtr]::Zero)',
    ]),
  );
  await real(0);
  try {
    await run.wait(const Duration(milliseconds: 300));
    final both = await pick('real');
    await run.step('two-selected');
    expect(both, isTrue);
  } finally {
    await real(2);
  }
});
