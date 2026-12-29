import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

/// 在這個 App 裡送出 macOS 睡眠、喚醒的通知（`NSWorkspace` 自己的通知中心，別的
/// App 收不到），機器不會真的睡。其他平台什麼都不做。
void postMacSleep() => _post('NSWorkspaceWillSleepNotification');
void postMacWake() => _post('NSWorkspaceDidWakeNotification');

typedef _Id = Pointer<Void>;

void _post(String name) {
  if (!Platform.isMacOS) return;
  final lib = DynamicLibrary.process();
  final malloc = lib
      .lookupFunction<
        Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)
      >('malloc');
  final free = lib.lookupFunction<Void Function(_Id), void Function(_Id)>(
    'free',
  );
  T withText<T>(String text, T Function(Pointer<Uint8>) use) {
    final bytes = utf8.encode(text);
    final at = malloc(bytes.length + 1);
    at.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..[bytes.length] = 0;
    try {
      return use(at);
    } finally {
      free(at.cast());
    }
  }

  final getClass = lib
      .lookupFunction<
        _Id Function(Pointer<Uint8>),
        _Id Function(Pointer<Uint8>)
      >('objc_getClass');
  final getSelector = lib
      .lookupFunction<
        _Id Function(Pointer<Uint8>),
        _Id Function(Pointer<Uint8>)
      >('sel_registerName');
  final send = lib
      .lookupFunction<_Id Function(_Id, _Id), _Id Function(_Id, _Id)>(
        'objc_msgSend',
      );
  final sendText = lib
      .lookupFunction<
        _Id Function(_Id, _Id, Pointer<Uint8>),
        _Id Function(_Id, _Id, Pointer<Uint8>)
      >('objc_msgSend');
  final sendTwo = lib
      .lookupFunction<
        Void Function(_Id, _Id, _Id, _Id),
        void Function(_Id, _Id, _Id, _Id)
      >('objc_msgSend');
  _Id cls(String name) => withText(name, getClass);
  _Id sel(String name) => withText(name, getSelector);

  final workspace = send(cls('NSWorkspace'), sel('sharedWorkspace'));
  final center = send(workspace, sel('notificationCenter'));
  final notification = withText(
    name,
    (text) => sendText(cls('NSString'), sel('stringWithUTF8String:'), text),
  );
  sendTwo(center, sel('postNotificationName:object:'), notification, workspace);
}
