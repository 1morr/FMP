// macOS 上量自己這個行程、安排自己的視窗。只給 `tool/perf/main.dart`：不進產品，
// 所以直接用 FFI 叫系統與 Objective-C runtime，不加原生程式碼。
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

  /// 系統認為這個視窗看得到（沒有整個被蓋住）。
  bool get visible => _integer(_window, 'occlusionState') & 2 != 0;
}
