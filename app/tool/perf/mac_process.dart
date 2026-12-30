// macOS 上量自己這個行程、安排自己的視窗。只給 `tool/perf/main.dart` 與
// `integration_test/real_run/` 的 `scale_*_app.dart`、`interface_size_app.dart`：不進
// 產品，所以直接用 FFI 叫系統與 Objective-C runtime，不加原生程式碼。
import 'dart:ffi';

final _process = DynamicLibrary.process();

final _clock = _process
    .lookupFunction<Uint64 Function(Int32), int Function(int)>(
      'clock_gettime_nsec_np',
    );

/// 這個行程到現在用掉的 CPU 時間（使用者加系統，所有執行緒），奈秒。
int cpuNanoseconds() => _clock(12); // CLOCK_PROCESS_CPUTIME_ID

final _malloc = _process
    .lookupFunction<
      Pointer<Uint8> Function(Size),
      Pointer<Uint8> Function(int)
    >('malloc');
final _rusage = _process
    .lookupFunction<
      Int32 Function(Int32, Int32, Pointer<Uint8>),
      int Function(int, int, Pointer<Uint8>)
    >('proc_pid_rusage');
final Pointer<Uint8> _usage = _malloc(1024);

/// 這個行程的實體記憶體（活動監視器「記憶體」那一欄），MB。放掉了、還沒還給系統的
/// 也算在內，靜止時就會跳幾十 MB，只拿來參考。
double footprintMegabytes(int pid) {
  if (_rusage(pid, 2, _usage) != 0) throw StateError('proc_pid_rusage failed');
  // rusage_info_v2：16 位元組的 uuid，接著 ri_phys_footprint 是第 8 個 uint64。
  return (_usage + 72).cast<Uint64>().value / 1e6;
}

final _mallocStatistics = _process
    .lookupFunction<
      Void Function(Pointer<Void>, Pointer<Uint8>),
      void Function(Pointer<Void>, Pointer<Uint8>)
    >('malloc_zone_statistics');

/// `malloc` 配出去還沒放掉的，MB。放掉了、還沒還給系統的不算。
double mallocMegabytes() {
  _mallocStatistics(nullptr, _usage);
  // malloc_statistics_t：blocks_in_use 補到 8 位元組，接著是 size_in_use。
  return (_usage.cast<Uint64>() + 1).value / 1e6;
}

/// 留住 [bytes] 位元組不放，每一頁都寫過：故意漏的那一種。
void leakNative(int bytes) {
  final block = _malloc(bytes);
  for (var i = 0; i < bytes; i++) {
    block[i] = i;
  }
}

final _mmap = _process
    .lookupFunction<
      Pointer<Uint8> Function(Pointer<Void>, Size, Int32, Int32, Int32, Int64),
      Pointer<Uint8> Function(Pointer<Void>, int, int, int, int, int)
    >('mmap');

/// 同 [leakNative]，但直接向系統要頁，不經過 `malloc`。
void leakPages(int bytes) {
  // PROT_READ | PROT_WRITE、MAP_PRIVATE | MAP_ANON
  final block = _mmap(nullptr, bytes, 3, 0x1002, -1, 0);
  if (block.address == -1) throw StateError('mmap failed');
  for (var i = 0; i < bytes; i++) {
    block[i] = i;
  }
}

final _pressureRelief = _process
    .lookupFunction<
      Size Function(Pointer<Void>, Size),
      int Function(Pointer<Void>, int)
    >('malloc_zone_pressure_relief');

/// 叫 `malloc` 把放掉的頁還給系統，實體記憶體才不會連它們一起算。
void returnFreedPages() => _pressureRelief(nullptr, 0);

typedef _Id = Pointer<Void>;
final _msgSend = _process.lookup<Void>('objc_msgSend');
final _getClass = _process
    .lookupFunction<_Id Function(Pointer<Uint8>), _Id Function(Pointer<Uint8>)>(
      'objc_getClass',
    );
final _selector = _process
    .lookupFunction<_Id Function(Pointer<Uint8>), _Id Function(Pointer<Uint8>)>(
      'sel_registerName',
    );

Pointer<Uint8> _cString(String s) {
  final p = _malloc(s.length + 1);
  for (var i = 0; i < s.length; i++) {
    p[i] = s.codeUnitAt(i);
  }
  p[s.length] = 0;
  return p;
}

final _selectors = <String, _Id>{};
_Id _sel(String name) => _selectors[name] ??= _selector(_cString(name));

_Id _object(_Id target, String name) => _msgSend
    .cast<NativeFunction<_Id Function(_Id, _Id)>>()
    .asFunction<_Id Function(_Id, _Id)>()(target, _sel(name));
int _integer(_Id target, String name) => _msgSend
    .cast<NativeFunction<Uint64 Function(_Id, _Id)>>()
    .asFunction<int Function(_Id, _Id)>()(target, _sel(name));
void _setInteger(_Id target, String name, int value) => _msgSend
    .cast<NativeFunction<Void Function(_Id, _Id, Int64)>>()
    .asFunction<void Function(_Id, _Id, int)>()(target, _sel(name), value);
void _setBool(_Id target, String name, bool value) => _msgSend
    .cast<NativeFunction<Void Function(_Id, _Id, Bool)>>()
    .asFunction<void Function(_Id, _Id, bool)>()(target, _sel(name), value);
void _setDouble(_Id target, String name, double value) => _msgSend
    .cast<NativeFunction<Void Function(_Id, _Id, Double)>>()
    .asFunction<void Function(_Id, _Id, double)>()(target, _sel(name), value);

final _Id _metal = _process.lookupFunction<_Id Function(), _Id Function()>(
  'MTLCreateSystemDefaultDevice',
)();

/// 這個行程的圖與畫布在 Metal 那邊還佔著的，MB。
double graphicsMegabytes() => _integer(_metal, 'currentAllocatedSize') / 1e6;

/// `NSRect`。
final class _Rect extends Struct {
  @Double()
  external double x;
  @Double()
  external double y;
  @Double()
  external double width;
  @Double()
  external double height;
}

/// `NSEventType` 裡用到的幾種。
enum MacMouse {
  leftDown(1),
  leftUp(2),
  rightDown(3),
  rightUp(4),
  moved(5),
  leftDragged(6);

  const MacMouse(this.code);

  final int code;
}

/// App 的視窗。UI 執行緒就是主執行緒（Flutter 3.47 的 macOS），所以能直接叫 AppKit。
class MacWindow {
  MacWindow.main()
    : _window = _object(
        _object(
          _object(_getClass(_cString('NSApplication')), 'sharedApplication'),
          'windows',
        ),
        'firstObject',
      );

  final _Id _window;

  /// 浮在最上面、幾乎透明、不收滑鼠、每個桌面都在：不會被蓋住，也不擋使用者。
  void floatUnseen() {
    _setDouble(_window, 'setAlphaValue:', .01);
    _setBool(_window, 'setIgnoresMouseEvents:', true);
    // canJoinAllSpaces | fullScreenAuxiliary
    _setInteger(_window, 'setCollectionBehavior:', 1 << 0 | 1 << 8);
    _setInteger(_window, 'setLevel:', 25); // NSStatusWindowLevel
    _object(_window, 'orderFrontRegardless');
  }

  /// 露出來，但不搶前景。
  void show() => _object(_window, 'orderFrontRegardless');

  /// 排到桌布底下：整個被別的視窗蓋住，系統不再要它的畫面。
  void sinkBelowDesktop() => _setInteger(
    _window,
    'setLevel:',
    -2147483629, // kCGDesktopWindowLevel - 1
  );

  /// 換成 [width]×[height]，左下角在主螢幕的 ([x], 0)。
  void resize(double x, double width, double height) => _msgSend
      .cast<
        NativeFunction<
          Void Function(_Id, _Id, Double, Double, Double, Double, Bool)
        >
      >()
      .asFunction<
        void Function(_Id, _Id, double, double, double, double, bool)
      >()(_window, _sel('setFrame:display:'), x, 0, width, height, true);

  /// Flutter 替這個視窗留著幾張畫布：畫面上的，加上輪流用的。一直在畫時是 2 到 6
  /// 張，停畫 1 秒後引擎清到只剩畫面上那張。引擎沒有公開這個數字；升級後若拿掉，會
  /// 丟錯，量測就不會過。
  int get canvases {
    final view = _own(_object(_window, 'contentViewController'), 'flutterView');
    final surfaces = _own(view, 'surfaceManager');
    return _integer(_own(surfaces, 'frontSurfaces'), 'count') +
        _integer(_own(surfaces, 'backBufferCache'), 'count');
  }

  /// [target] 的 [name]；沒有這個方法時丟錯，不讓 Objective-C runtime 直接當掉。
  static _Id _own(_Id target, String name) {
    if (!_responds(target, name)) {
      throw StateError('the engine has no $name any more');
    }
    return _object(target, name);
  }

  static bool _responds(_Id target, String name) =>
      _msgSend
          .cast<NativeFunction<Bool Function(_Id, _Id, _Id)>>()
          .asFunction<bool Function(_Id, _Id, _Id)>()(
        target,
        _sel('respondsToSelector:'),
        _sel(name),
      );

  /// 直接送一個滑鼠事件給視窗，走原生端完整的路；系統的游標不動。[x]、[y] 從視窗
  /// 左上量，[height] 是視窗的高。
  void mouse(
    MacMouse type,
    double x,
    double y, {
    required double height,
    int clicks = 1,
  }) {
    final event =
        _msgSend
            .cast<
              NativeFunction<
                _Id Function(
                  _Id,
                  _Id,
                  Uint64,
                  Double,
                  Double,
                  Uint64,
                  Double,
                  Int64, //
                  _Id,
                  Int64,
                  Int64,
                  Float,
                )
              >
            >()
            .asFunction<
              _Id Function(
                _Id,
                _Id,
                int,
                double,
                double,
                int,
                double,
                int, //
                _Id,
                int,
                int,
                double,
              )
            >()(
          _getClass(_cString('NSEvent')),
          _sel(
            'mouseEventWithType:location:modifierFlags:timestamp:windowNumber:'
            'context:eventNumber:clickCount:pressure:',
          ),
          type.code,
          x,
          height - y,
          0,
          _clock(8) / 1e9, // CLOCK_UPTIME_RAW：NSEvent 的時間從開機起算
          _integer(_window, 'windowNumber'),
          nullptr,
          0,
          clicks,
          type == MacMouse.leftDown || type == MacMouse.leftDragged ? 1 : 0,
        );
    // 移動與右鍵不經過視窗的分派（它看真正的游標與選單），直接給 Flutter 的
    // controller。
    final direct = switch (type) {
      MacMouse.moved => 'mouseMoved:',
      MacMouse.rightDown => 'rightMouseDown:',
      MacMouse.rightUp => 'rightMouseUp:',
      _ => null,
    };
    _msgSend
        .cast<NativeFunction<Void Function(_Id, _Id, _Id)>>()
        .asFunction<void Function(_Id, _Id, _Id)>()(
      direct == null ? _window : _object(_window, 'contentViewController'),
      _sel(direct ?? 'sendEvent:'),
      event,
    );
  }

  /// 輸入法會把候選字放在哪：正在打字的輸入框第一個字的框，從視窗左上量
  /// （`NSTextInputClient` 的 `firstRectForCharacterRange:`，系統問的就是它）。沒有在
  /// 打字時是 null。
  ({double x, double y, double width, double height})? get inputRect {
    final client = _object(_window, 'firstResponder');
    const name = 'firstRectForCharacterRange:actualRange:';
    if (client == nullptr || !_responds(client, name)) return null;
    final rect =
        _msgSend
            .cast<
              NativeFunction<
                _Rect Function(_Id, _Id, Uint64, Uint64, Pointer<Void>)
              >
            >()
            .asFunction<_Rect Function(_Id, _Id, int, int, Pointer<Void>)>()(
          client,
          _sel(name),
          0,
          0,
          nullptr,
        );
    final frame = _msgSend
        .cast<NativeFunction<_Rect Function(_Id, _Id)>>()
        .asFunction<_Rect Function(_Id, _Id)>()(_window, _sel('frame'));
    return (
      x: rect.x - frame.x,
      y: frame.y + frame.height - rect.y - rect.height,
      width: rect.width,
      height: rect.height,
    );
  }

  /// 系統認為這個視窗看得到（沒有整個被蓋住）。
  bool get visible => _integer(_window, 'occlusionState') & 2 != 0;
}
