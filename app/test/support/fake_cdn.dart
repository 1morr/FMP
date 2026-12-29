import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// 只聽 127.0.0.1 的假 CDN，會照 [behave] 說的出錯：給轉送與音訊後端的測試用。
/// 檔案內容是 [body]，支援 `Range: bytes=<from>-<to>`。
class FakeCdn {
  FakeCdn._(this._server, this.body) {
    _server.listen((request) => unawaited(_handle(request)));
  }

  static Future<FakeCdn> start(Uint8List body) async =>
      FakeCdn._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), body);

  final HttpServer _server;
  final Uint8List body;

  /// 這個請求怎麼回；預設照常。
  CdnReply Function(HttpRequest request) behave = (_) => const CdnReply();

  /// 收到的請求：查詢字串、`Range` 與 header。
  final requests =
      <({String query, String range, Map<String, String> headers})>[];

  /// 真的送出去的位元組數（播放器或轉送收下的）。
  int sent = 0;
  final _open = <Socket>{};

  Uri url([String query = '']) => Uri.parse(
    'http://127.0.0.1:${_server.port}/a.m4s${query.isEmpty ? '' : '?$query'}',
  );

  Future<void> _handle(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    requests.add((
      query: request.uri.query,
      range: headers['range'] ?? '',
      headers: headers,
    ));
    final reply = behave(request);
    final response = request.response;
    if (reply.hang) {
      _open.add(await response.detachSocket(writeHeaders: false));
      return;
    }
    if (reply.status case final status?) {
      response.statusCode = status;
      if (reply.location case final location?) {
        response.headers.set('location', location);
      }
      await response.close();
      return;
    }
    final range = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(headers['range']!)!;
    final start = int.parse(range[1]!);
    if (start >= body.length) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      await response.close();
      return;
    }
    final asked = int.tryParse(range[2]!) ?? body.length - 1;
    final end = asked < body.length ? asked : body.length - 1;
    response
      ..statusCode = HttpStatus.partialContent
      ..contentLength = end - start + 1
      ..headers.set('content-range', 'bytes $start-$end/${body.length}')
      ..headers.set('content-type', 'video/mp4');
    final socket = await response.detachSocket();
    _open.add(socket);
    final stop = reply.cutAfter == null
        ? end + 1
        : (start + reply.cutAfter!).clamp(start, end + 1);
    try {
      for (var at = start; at < stop;) {
        final to = at + 64 * 1024 < stop ? at + 64 * 1024 : stop;
        socket.add(Uint8List.sublistView(body, at, to));
        await socket.flush();
        sent += to - at;
        at = to;
      }
    } on Object {
      // 對方不要了。
    }
    _open.remove(socket);
    socket.destroy();
  }

  Future<void> close() async {
    for (final socket in [..._open]) {
      socket.destroy();
    }
    await _server.close(force: true);
  }
}

/// [FakeCdn] 怎麼回一個請求。
class CdnReply {
  const CdnReply({
    this.status,
    this.location,
    this.hang = false,
    this.cutAfter,
  });

  /// 只回這個狀態碼。
  final int? status;

  /// 和 [status] 一起給：轉址去哪。
  final String? location;

  /// 接了連線卻不給任何資料。
  final bool hang;

  /// 給了這麼多位元組就斷線。
  final int? cutAfter;
}
