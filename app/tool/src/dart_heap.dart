import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 從外面連到量測用 App 的 Dart VM service（profile 版才有）：叫它回收垃圾、問 heap
/// 還用著多少。不放在 App 裡，收發的東西才不會算進它自己的 heap。
class DartHeap {
  DartHeap._(this._socket) {
    _socket.listen((message) {
      final answer = jsonDecode(message as String) as Map<String, Object?>;
      _waiting.remove(answer['id'])?.complete(answer);
    });
  }

  static Future<DartHeap> open(String uri) async {
    try {
      return DartHeap._(await WebSocket.connect(uri));
    } on Object catch (error) {
      // 握手失敗的訊息帶著整個網址。
      throw StateError('the VM service: ${hideService('$error', uri)}');
    }
  }

  final WebSocket _socket;
  final _waiting = <Object?, Completer<Map<String, Object?>>>{};
  var _id = 0;

  /// 叫 [method]，只收 [type] 這一種回覆。isolate 已經結束時 VM service 照樣回
  /// `result`，裡面是 `Sentinel`：那不是做好了。
  Future<Map<String, Object?>> _call(
    String method,
    String type, [
    Map<String, Object?> params = const {},
  ]) async {
    final id = '${_id++}';
    final answer = _waiting[id] = Completer();
    _socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    final got = await answer.future.timeout(const Duration(seconds: 10));
    if (got['result'] case final Map<String, Object?> result) {
      if (result['type'] == type) return result;
      throw StateError('$method answered ${result['type']}, not $type');
    }
    throw StateError('$method: ${got['error']}');
  }

  Future<void> close() => _socket.close();

  /// 每一組 isolate 各整個回收一次。
  ///
  /// 用 VM 自己的 `_collectAllGarbage`：公開的 `getAllocationProfile(gc: true)` 會
  /// 順便送回每個類別的統計，光那份回應就讓 App 多出十幾 MB。升級 Dart 後沒有這個
  /// 方法時會丟錯，量測就不會過，不會默默沒回收。
  Future<void> collect() async {
    final vm = await _call('getVM', 'VM');
    final seen = <Object?>{};
    for (final isolate in vm['isolates']! as List) {
      final {'id': id, 'isolateGroupId': group} = isolate as Map;
      if (seen.add(group)) {
        await _call('_collectAllGarbage', 'Success', {'isolateId': id});
      }
    }
    if (seen.isEmpty) throw StateError('getVM: no isolate to collect');
  }

  /// 所有 isolate 的 heap 裡用掉的，MB。
  Future<double> usedMegabytes() async {
    final vm = await _call('getVM', 'VM');
    final groups = vm['isolateGroups']! as List;
    if (groups.isEmpty) throw StateError('getVM: no heap to read');
    var used = 0;
    for (final group in groups) {
      final usage = await _call('getIsolateGroupMemoryUsage', 'MemoryUsage', {
        'isolateGroupId': (group as Map)['id'],
      });
      used += usage['heapUsage']! as int;
    }
    return used / 1e6;
  }
}

/// [text] 裡連 VM service 的一次性密碼換成 `***`：[uri] 的路徑，除了結尾的 `ws`。
String hideService(String text, String? uri) {
  if (uri == null) return text;
  var hidden = text;
  for (final part in Uri.parse(uri).pathSegments) {
    if (part.isEmpty || part == 'ws') continue;
    for (final written in {part, Uri.encodeComponent(part)}) {
      hidden = hidden.replaceAll(written, '***');
    }
  }
  return hidden;
}
