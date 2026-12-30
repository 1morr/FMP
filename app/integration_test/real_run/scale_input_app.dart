import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/theme/appearance.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/volume.dart';
import 'package:fmp/ui/common/track_row.dart';
import 'package:fmp/ui/now_playing/transport_bar.dart';
import 'package:fmp/ui/now_playing/volume_button.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:fmp/ui/shell/queue_panel.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../tool/perf/mac_process.dart';
import 'scale_pages_app.dart' show capture, deliver;
import 'window_app.dart';

/// 票 073：介面放大後，點擊、拖動都落在看到的位置。滑鼠事件送給原生的視窗
/// （`MacWindow.mouse`），走 AppKit、引擎、縮放的換算到畫面，系統的游標不動。
///
///     flutter build macos --profile -t integration_test/real_run/scale_input_app.dart
///     integration_test/real_run/scale_run.py <FMP Dev.app> <輸出目錄> FMP_SIZE=2560x1400 FMP_FIXED=auto
///
/// `FMP_FIXED` 是設定存的字串（`auto`、`140`）。每一項一行放進 `checks.jsonl`，每一步
/// 存一張圖；做完交 `done` 檔並結束。
Future<void> main() async {
  final env = Platform.environment;
  final run = _Run();
  try {
    await run.start(env['FMP_SIZE']!, env['FMP_FIXED'] ?? 'auto');
    await run.done('ok');
  } on Object catch (error, stack) {
    await run.done('$error\n$stack');
  }
  exit(0);
}

class _Run {
  late final MacWindow _window;
  late final ProviderContainer _container;
  late final Element _navigator;
  int _shots = 0;

  /// 交出每一項的結果，再說做完了。
  Future<void> done(String how) async {
    await deliver('checks.jsonl', utf8.encode('${_checks.join('\n')}\n'));
    await deliver('done', utf8.encode(how));
  }

  final _checks = <String>[];

  void check(String name, {required bool ok, Object? saw}) => _checks.add(
    jsonEncode({'check': name, 'ok': ok, 'saw': '$saw', 'scale': _scale}),
  );

  double get _scale => InterfaceScale.of(_navigator);

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> shot(String name) =>
      capture('${'${++_shots}'.padLeft(2, '0')}-$name.png');

  Element? find(bool Function(Widget w) test) {
    Element? found;
    void visit(Element e) {
      if (found != null) return;
      if (test(e.widget)) {
        found = e;
      } else {
        e.visitChildren(visit);
      }
    }

    WidgetsBinding.instance.rootElement!.visitChildren(visit);
    return found;
  }

  List<Element> all(bool Function(Widget w) test) {
    final found = <Element>[];
    void visit(Element e) {
      if (test(e.widget)) found.add(e);
      e.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement!.visitChildren(visit);
    return found;
  }

  /// [element] 在視窗上的框（點，從左上量）。
  Rect onWindow(Element element) {
    final box = element.renderObject! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    return Rect.fromPoints(rect.topLeft * _scale, rect.bottomRight * _scale);
  }

  double get _height {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return view.physicalSize.height / view.devicePixelRatio;
  }

  double get _width {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    return view.physicalSize.width / view.devicePixelRatio;
  }

  void send(MacMouse type, Offset at, {int clicks = 1}) =>
      _window.mouse(type, at.dx, at.dy, height: _height, clicks: clicks);

  Future<void> move(Offset at) async {
    send(MacMouse.moved, at);
    await wait(300);
  }

  Future<void> click(Offset at) async {
    send(MacMouse.leftDown, at);
    await wait(30);
    send(MacMouse.leftUp, at);
    await wait(500);
  }

  Future<void> drag(
    Offset from,
    Offset to, {
    Future<void> Function()? held,
  }) async {
    send(MacMouse.leftDown, from);
    await wait(50);
    for (var i = 1; i <= 20; i++) {
      send(MacMouse.leftDragged, Offset.lerp(from, to, i / 20)!);
      await wait(16);
    }
    await wait(250);
    await held?.call();
    send(MacMouse.leftUp, to);
    await wait(600);
  }

  Future<void> start(String size, String fixed) async {
    final app = await openWindowApp();
    _navigator = app.navigator;
    _container = app.container;
    _window = MacWindow.main()..floatUnseen();
    WidgetsBinding.instance.handleAppLifecycleStateChanged(
      AppLifecycleState.resumed,
    );
    final [width, height] = [
      for (final side in size.split('x')) double.parse(side),
    ];
    _window.resize(0, width, height);
    final setting = _container.read(interfaceSizeProvider.notifier);
    await setting.set(setting.decode(fixed)!.value);
    await wait(1500);
    await shot('home');
    final router = GoRouter.of(_navigator);
    String path() => router.routerDelegate.currentConfiguration.uri.path;

    // 點側欄（細欄）的設定，再點回首頁。
    for (final to in [Destination.settings, Destination.home]) {
      final label = find((w) => w is Text && w.data == to.label(t))!;
      await click(onWindow(label).center);
      check(
        'click ${to.name} in the side bar',
        ok: path() == to.path,
        saw: path(),
      );
    }

    // 頁面標題右邊的空白處。
    final blank = Offset(_width * .45, 60);
    // 佇列看得到的第幾列；播過的捲在上面，不算。
    Element row(int i) {
      final next = onWindow(find((w) => w is Text && w.data == '接下來')!);
      return all((w) => w is TrackRow)
          .where((e) => onWindow(e).left > _width / 2)
          .where((e) => onWindow(e).top >= next.bottom)
          .elementAt(i);
    }

    // 佇列的一列按右鍵：選單的角貼著游標。
    if (find((w) => w is QueuePanel) != null) {
      final at = onWindow(row(1)).center;
      send(MacMouse.rightDown, at);
      await wait(30);
      send(MacMouse.rightUp, at);
      await wait(700);
      final menu = find((w) => '${w.runtimeType}'.startsWith('_GlassMenu<'));
      final rect = menu == null ? null : onWindow(menu);
      check(
        'the right-click menu opens at the pointer',
        ok: rect != null && rect.inflate(12).contains(at),
        saw: 'pointer ${_p(at)}, menu ${_r(rect)}',
      );
      await shot('menu');
      await click(blank);
      check(
        'a click outside closes the menu',
        ok: find((w) => '${w.runtimeType}'.startsWith('_GlassMenu<')) == null,
      );

      // 拖佇列的一列往下兩列。
      List<String> order() => [
        for (final e in _container.read(queueProvider).entries.skip(6).take(5))
          e.track.ref.trackId,
      ];
      await move(onWindow(row(0)).center);
      final before = order();
      final handles = all((w) => w.key == const Key('queue-drag-handle'));
      final line = onWindow(row(0));
      final handle = handles
          .map((e) => onWindow(e).center)
          .firstWhere(line.contains);
      await drag(
        handle,
        handle + Offset(0, line.height * 2),
        held: () => shot('queue-drag'),
      );
      check(
        'dragging a queue row two rows down moves it',
        ok:
            '${order()}' ==
            '${[before[1], before[2], before[0], before[3], before[4]]}',
        saw: '$before -> ${order()}',
      );

      // 拖右側面板的左緣。
      final edge = onWindow(find((w) => w is QueuePanelHandle)!).center;
      final wide = onWindow(find((w) => w is QueuePanel)!).width;
      await drag(edge, edge - const Offset(60, 0));
      final now = onWindow(find((w) => w is QueuePanel)!).width;
      check(
        'the queue panel follows the pointer by 60',
        ok: (now - wide - 60).abs() < 1.5,
        saw: '$wide -> $now',
      );
    }

    // 點搜尋欄開始打字：系統問到的插入點要在看到的插入點上，候選字才不會偏。
    await click(onWindow(find((w) => w is EditableText)!).center);
    await wait(500);
    final field = find((w) => w is EditableText);
    if (field != null) {
      final editable = ((field as StatefulElement).state as EditableTextState)
          .renderEditable;
      final caret = editable.getLocalRectForCaret(
        const TextPosition(offset: 0),
      );
      final seen = editable.localToGlobal(caret.topLeft) * _scale;
      final told = _window.inputRect;
      check(
        'the input method is told where the caret is seen',
        ok:
            told != null &&
            (told.x - seen.dx).abs() < 2 &&
            (told.y - seen.dy).abs() < 3,
        saw:
            'told $told, seen ${_p(seen)} (unscaled would be ${_p(seen / _scale)})',
      );
      await shot('typing');
      router.go(Destination.home.path);
      await wait(600);
    }

    // 播放列拖進度到一半，時間照看到的位置。
    final bar = onWindow(find((w) => w.key == const Key('transport-seek'))!);
    final y = bar.center.dy;
    seeks.clear();
    await drag(
      Offset(bar.left + bar.width * .3, y),
      Offset(bar.left + bar.width * .5, y),
      held: () => shot('seek'),
    );
    final total = const Duration(seconds: 249).inMilliseconds;
    check(
      'dragging the progress to the middle seeks to the middle',
      ok:
          seeks.isNotEmpty &&
          (seeks.last.inMilliseconds / total - .5).abs() < .003,
      saw: seeks,
    );

    // 音量浮層：右緣和播放列對齊（決定 0162），拖到四分之一。
    await move(onWindow(find((w) => w is VolumeButton)!).center);
    await wait(500);
    final slider = find((w) => w is VolumeSlider);
    if (slider == null) {
      check('the volume slider opens', ok: false);
    } else {
      await shot('volume');
      final glass = _around(slider, 'Glass');
      final right = onWindow(find((w) => w is TransportBar)!).right;
      check(
        'the volume slider ends where the bar ends',
        ok: glass != null && (onWindow(glass).right - right).abs() < 1,
        saw: '${glass == null ? null : onWindow(glass).right} / $right',
      );
      final track = onWindow(slider);
      final from = _container.read(volumeProvider).level;
      await move(track.center);
      await drag(
        track.center,
        Offset(track.left + track.width * .25, track.center.dy),
      );
      final level = _container.read(volumeProvider).level;
      check(
        'dragging the volume to a quarter sets a quarter',
        ok: (level - .25).abs() < .04,
        saw: '$from -> $level',
      );
      await move(blank);
      await wait(500);
    }

    // 點播放列打開播放頁，途中拍封面。
    final open = onWindow(find((w) => w.key == const Key('transport-open'))!);
    send(MacMouse.leftDown, open.centerLeft + const Offset(20, 0));
    await wait(20);
    send(MacMouse.leftUp, open.centerLeft + const Offset(20, 0));
    for (var i = 0; i < 4; i++) {
      await wait(60);
      await shot('player-opening-$i');
    }
    await wait(900);
    check(
      'a click on the bar opens the player',
      ok: find((w) => w is PlayerPage) != null,
    );
    await shot('player');
    await click(
      onWindow(find((w) => w.key == const Key('player-collapse'))!).center,
    );
    await wait(900);
    check(
      'its collapse button closes it',
      ok: find((w) => w is PlayerPage) == null,
    );

    // 雙擊頂端空白處：放到最大，再雙擊放回去。
    final sizes = [Size(_width, _height)];
    // 途中每一格的比例：直接到目的地的那一級，不一級一級走。
    final scales = <double>[];
    void note(Duration _) {
      if (scales.lastOrNull != _scale) scales.add(_scale);
    }

    WidgetsBinding.instance.addPersistentFrameCallback(note);
    for (var i = 0; i < 2; i++) {
      final top = Offset(_width * .45, 12);
      for (var c = 1; c <= 2; c++) {
        send(MacMouse.leftDown, top, clicks: c);
        await wait(20);
        send(MacMouse.leftUp, top, clicks: c);
        await wait(60);
      }
      await wait(1500);
      sizes.add(Size(_width, _height));
    }
    check(
      'double-clicking the top changes the window and changes it back',
      ok: sizes[1] != sizes[0] && sizes[2] == sizes[0],
      saw: [for (final s in sizes) '${s.width}x${s.height}'],
    );
    check(
      'the interface goes straight to its new size',
      ok: scales.length <= 3,
      saw: scales,
    );
    await shot('after');
  }

  // profile 版的 Offset、Rect 不印數字。
  static String _p(Offset o) =>
      '(${o.dx.toStringAsFixed(1)}, ${o.dy.toStringAsFixed(1)})';
  static String _r(Rect? r) =>
      r == null ? 'none' : '${_p(r.topLeft)}–${_p(r.bottomRight)}';

  Element? _around(Element element, String type) {
    Element? found;
    element.visitAncestorElements((e) {
      if ('${e.widget.runtimeType}' == type) found = e;
      return found == null;
    });
    return found;
  }
}
