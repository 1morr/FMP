import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:fmp/platform/form_factor.dart';

/// 自動放大時一級多大：每一種比例都是新的字級，全部的字要重畫，所以分成看不出來的
/// 小級，拖動視窗才不會每一格都重畫。0 是不分級（連續）。
const interfaceScaleStep = .005;

/// 視窗（還沒放大的邏輯大小）是 [window] 時，介面放大成幾倍（決定 0153）。
///
/// [fixed] 是 null 時跟著視窗：1440×810 以下是 1，寬高都要夠才變大，2560×1300 到
/// 1.2，中間每 [step] 一級，一律往下取：同樣大小的視窗永遠是同一級，停在兩級中間不會
/// 來回跳。給了 [fixed] 就用它，放不下時退到放得下的最大值：放大後至少還有
/// 600 寬（不會因此換成手機版面）、560 高（視窗最小的高度），最低 1。
double interfaceScale(
  Size window, {
  double? fixed,
  double step = interfaceScaleStep,
}) {
  if (fixed != null) {
    // 多要一點點：剛好除到 600 時，浮點誤差會變成 599.999，就換成手機版面了。
    const slack = 1e-6;
    final fits = math.min(
      window.width / (WidthClass.mediumFrom + slack),
      window.height / (560 + slack),
    );
    return math.max(1, math.min(fixed, fits));
  }
  final wide = (window.width - 1440) / (2560 - 1440);
  final tall = (window.height - 810) / (1300 - 810);
  final grown = .2 * math.min(wide, tall).clamp(0.0, 1.0);
  // 多加一點點：剛好在級上時，浮點誤差會掉到下一級。
  return 1 + (step == 0 ? grown : (grown / step + 1e-9).floor() * step);
}

/// 讓「一個邏輯像素等於幾個實體像素」可以變：版面照縮小後的大小排、用更多像素畫，
/// 字不糊，玻璃與裁切也不用另外處理。指標事件與輸入法的位置在這裡一起換算。
///
/// 樹上有 [InterfaceScale] 才會放大，它讀 [interfaceScaleNow] 換 [MediaQuery]。比例
/// 是 1 時每一步都走 Flutter 原本的路。測試的 binding 也接得上這個 mixin。
mixin InterfaceScaleBinding on WidgetsBinding {
  static InterfaceScaleBinding? _instance;

  /// 現在的 binding；用的是沒有縮放的 binding（多數測試）時是 null。
  static InterfaceScaleBinding? get maybeInstance => _instance;

  /// 現在放大幾倍。視窗或設定變了才重算一次，同一格裡大家讀的是同一個值。
  double get interfaceScaleNow => _scale;
  double _scale = 1;

  /// 不分級的話是幾倍；見 [InterfaceScale.slackOf]。
  double _steady = 1;

  /// 視窗正自己走去多大（最大化、還原、進出全螢幕的動畫）；沒有時是 null。
  Size? _goingTo;

  bool _on = false;
  double? _fixed;

  late final ui.PointerDataPacketCallback? _unscaledPointers;

  @override
  void initInstances() {
    super.initInstances();
    _instance = this;
    _unscaledPointers = platformDispatcher.onPointerDataPacket;
    platformDispatcher.onPointerDataPacket = _handlePointers;
  }

  /// [on] 是假時不放大；[fixed] 見 [interfaceScale]。
  void setInterfaceScale({required bool on, double? fixed}) {
    if (on == _on && fixed == _fixed) return;
    _on = on;
    _fixed = fixed;
    for (final view in renderViews) {
      view.configuration = createViewConfigurationFor(view);
    }
  }

  /// 視窗要用動畫一次走到 [size]，走完再給 null：比例直接用目的地的那一級，不跟著
  /// 動畫一級一級變。
  void windowGoingTo(Size? size) {
    if (size == _goingTo) return;
    _goingTo = size;
    handleMetricsChanged();
  }

  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) {
    final plain = super.createViewConfigurationFor(renderView);
    final view = renderView.flutterView;
    final window = _goingTo ?? view.physicalSize / view.devicePixelRatio;
    final scale = _on ? interfaceScale(window, fixed: _fixed) : 1.0;
    _steady = _on ? interfaceScale(window, fixed: _fixed, step: 0) : 1;
    if (scale != _scale) {
      _scale = scale;
      _followScale();
    }
    if (scale == 1) return plain;
    final ratio = plain.devicePixelRatio * scale;
    return ViewConfiguration(
      physicalConstraints: plain.physicalConstraints,
      logicalConstraints: plain.physicalConstraints / ratio,
      devicePixelRatio: ratio,
    );
  }

  // ---------------------------------------------------------------- 指標

  final _pendingPointers = Queue<PointerEvent>();

  /// 滑鼠最後在哪（實體像素）；離開視窗後是 null。
  ui.PointerData? _mouse;

  /// 照 [GestureBinding] 的處理，只差換算的比例；它的換算是私有的，改不到。
  void _handlePointers(ui.PointerDataPacket packet) {
    for (final data in packet.data) {
      if (data.kind != ui.PointerDeviceKind.mouse) continue;
      _mouse = data.change == ui.PointerChange.remove ? null : data;
    }
    if (_scale == 1) return _unscaledPointers?.call(packet);
    try {
      _pendingPointers.addAll(
        PointerEventConverter.expand(packet.data, _pointerRatio),
      );
      if (!locked) _flushPointers();
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'interface scale',
          context: ErrorDescription('while handling a pointer data packet'),
        ),
      );
    }
  }

  double? _pointerRatio(int viewId) {
    final ratio = platformDispatcher.view(id: viewId)?.devicePixelRatio;
    return ratio == null ? null : ratio * _scale;
  }

  void _flushPointers() {
    while (_pendingPointers.isNotEmpty) {
      handlePointerEvent(_pendingPointers.removeFirst());
    }
  }

  @override
  void unlocked() {
    super.unlocked();
    _flushPointers();
  }

  // ---------------------------------------------------------------- 比例變了

  bool _following = false;

  /// 滑鼠沒動、輸入框也沒動，但它們的換算變了：這一格排完後各補一次。
  void _followScale() {
    if (_following) return;
    _following = true;
    addPostFrameCallback((_) {
      _following = false;
      final mouse = _mouse;
      if (mouse != null && mouse.buttons == 0) {
        final ratio = _pointerRatio(mouse.viewId);
        if (ratio != null) {
          handlePointerEvent(
            PointerHoverEvent(
              viewId: mouse.viewId,
              device: mouse.device,
              kind: mouse.kind,
              position: Offset(mouse.physicalX, mouse.physicalY) / ratio,
            ),
          );
        }
      }
      final field = _textField;
      if (field != null) {
        SystemChannels.textInput.invokeMethod<void>(_fieldPlace, field);
      }
    });
  }

  // ---------------------------------------------------------------- 輸入法

  static const _fieldPlace = 'TextInput.setEditableSizeAndTransform';

  /// 正在打字的輸入框最後報的位置（還沒換算）；沒有在打字時是 null。
  Object? _textField;

  /// 送給平台的訊息。輸入框的位置 Flutter 照放大後的座標給，平台當成視窗的座標，候選字
  /// 視窗會偏掉，在這裡換算；其他訊息原樣送出。
  ByteData? scaleOutgoing(String channel, ByteData? message) {
    if (channel != SystemChannels.textInput.name || message == null) {
      return message;
    }
    final codec = SystemChannels.textInput.codec;
    final call = codec.decodeMethodCall(message);
    if (call.method == 'TextInput.clearClient') _textField = null;
    if (call.method != _fieldPlace) return message;
    final place = call.arguments as Map<String, dynamic>;
    _textField = place;
    if (_scale == 1) return message;
    final transform = Matrix4.fromList([
      for (final value in place['transform'] as List) (value as num).toDouble(),
    ]);
    return codec.encodeMethodCall(
      MethodCall(_fieldPlace, {
        ...place,
        'transform': (Matrix4.diagonal3Values(
          _scale,
          _scale,
          1,
        )..multiply(transform)).storage,
      }),
    );
  }
}

/// App 的 binding。`main` 在開 App 前建立它。
class FmpBinding extends WidgetsFlutterBinding with InterfaceScaleBinding {
  static FmpBinding? _instance;

  static FmpBinding ensureInitialized() => _instance ??= FmpBinding();

  @override
  BinaryMessenger createBinaryMessenger() =>
      _ScaledMessenger(super.createBinaryMessenger(), scaleOutgoing);
}

class _ScaledMessenger extends BinaryMessenger {
  _ScaledMessenger(this._platform, this._outgoing);

  final BinaryMessenger _platform;
  final ByteData? Function(String channel, ByteData? message) _outgoing;

  @override
  Future<ByteData?>? send(String channel, ByteData? message) =>
      _platform.send(channel, _outgoing(channel, message));

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      _platform.setMessageHandler(channel, handler);

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) =>
      // ignore: deprecated_member_use -- 介面還要求實作它，只能照樣轉過去
      _platform.handlePlatformMessage(channel, data, callback);
}

/// 掛在 App 的根：讓整個介面照視窗或 [fixed] 放大，並把 [MediaQuery] 換成放大後的
/// 大小。文字大小（`textScaler`）與其他系統設定照舊。手機與平板不放大。
class InterfaceScale extends StatefulWidget {
  const InterfaceScale({super.key, this.fixed, required this.child});

  /// 固定的倍數；null 是跟著視窗。
  final double? fixed;
  final Widget child;

  /// 這個平台能不能放大：電腦才行。
  static bool get supported => Density.current == Density.pointer;

  /// 現在放大幾倍；沒有放大時是 1。
  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_InterfaceScaleScope>()
          ?.scale ??
      1;

  /// 版面因為分級放大而多出來的寬度，0 到 8 點。升一級時版面會窄這麼多，所以拖動視窗
  /// 會經過的版面分界（幾欄、面板多寬）要先扣掉它再比，才不會換過去又換回來。
  static double slackOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_InterfaceScaleScope>()
          ?.slack ??
      0;

  /// 現在跟著視窗放大，不是固定的大小。
  static bool followsWindow(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_InterfaceScaleScope>()
          ?.followsWindow ??
      true;

  @override
  State<InterfaceScale> createState() => _InterfaceScaleState();
}

class _InterfaceScaleState extends State<InterfaceScale>
    with WidgetsBindingObserver {
  final _binding = InterfaceScale.supported
      ? InterfaceScaleBinding.maybeInstance
      : null;

  void _apply() => _binding?.setInterfaceScale(on: true, fixed: widget.fixed);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _apply();
  }

  /// 視窗大小沒變、比例變了（[InterfaceScaleBinding.windowGoingTo]）也要重建。
  @override
  void didChangeMetrics() {
    if ((_binding?.interfaceScaleNow ?? 1) != _shown) setState(() {});
  }

  double _shown = 1;

  @override
  void didUpdateWidget(InterfaceScale old) {
    super.didUpdateWidget(old);
    _apply();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _binding?.setInterfaceScale(on: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 視窗大小一變這裡就重建，這時 binding 已經算好新的比例。
    final media = MediaQuery.of(context);
    final scale = _shown = _binding?.interfaceScaleNow ?? 1;
    final width = media.size.width;
    return _InterfaceScaleScope(
      scale: scale,
      slack: width / scale - width / (_binding?._steady ?? 1),
      followsWindow: _binding == null || widget.fixed == null,
      child: MediaQuery(
        data: scale == 1
            ? media
            : media.copyWith(
                size: media.size / scale,
                devicePixelRatio: media.devicePixelRatio * scale,
                padding: media.padding / scale,
                viewPadding: media.viewPadding / scale,
                viewInsets: media.viewInsets / scale,
              ),
        child: widget.child,
      ),
    );
  }
}

class _InterfaceScaleScope extends InheritedWidget {
  const _InterfaceScaleScope({
    required this.scale,
    required this.slack,
    required this.followsWindow,
    required super.child,
  });

  final double scale;
  final double slack;
  final bool followsWindow;

  @override
  bool updateShouldNotify(_InterfaceScaleScope old) =>
      old.scale != scale ||
      old.slack != slack ||
      old.followsWindow != followsWindow;
}
