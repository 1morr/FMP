import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// 只聽 127.0.0.1 的假 CDN：預設回一段產生出來的無聲 WAV，也可以給任意
/// 內容（例如 `FragmentedMp4`），給 integration_test 讓真的原生播放器播
/// （零聯網：原生播放器的連線不經 Dart 的 `HttpOverrides`，所以不能讓它連外）。
///
/// 照 CDN 的行為支援 `Range`（AVPlayer 要求伺服器支援位元組範圍）。設了
/// [requiredHeaders] 時，少帶或帶錯的請求回 403，像 B 站 CDN 檢查 Referer
/// 一樣：播得起來就證明串流的 header 有帶到原生播放器的請求上。
/// [requireBrowserUserAgent] 為真時，`User-Agent` 不是瀏覽器的（不以
/// `Mozilla/` 開頭，例如 ExoPlayer 或 AVPlayer 自己的）也回 403，像 B 站
/// 部分串流網址那樣（brief 事實 F22）。設了 [cutAfterBytes] 時，每個回應
/// 傳到那麼多位元組就關掉連線，像 B 站 CDN 偶爾中途斷線（事實 F24）。
/// [refuse] 對某個網址回真時回 403，像過期或簽名不對的串流網址。
/// 設了 [bytesPerSecond] 時，所有連線合起來一秒最多給這麼多；[delay] 是每個請求
/// 先等多久才回。
class LocalAudioServer {
  LocalAudioServer._(
    this._server,
    this._body,
    this._contentType,
    this._name,
    this.requiredHeaders,
    this.requireBrowserUserAgent,
    this.cutAfterBytes,
    this.refuse,
    this.bytesPerSecond,
    this.delay,
  ) {
    _server.listen(_handle);
  }

  /// 在 127.0.0.1 的任一個空埠開始服務 [length] 長的無聲 WAV；給了 [body]
  /// 就改服務它，Content-Type 是 [contentType]、檔名是 [name]。
  static Future<LocalAudioServer> start({
    Duration length = const Duration(seconds: 30),
    Uint8List? body,
    ContentType? contentType,
    String name = 'silence.wav',
    Map<String, String> requiredHeaders = const {},
    bool requireBrowserUserAgent = false,
    int? cutAfterBytes,
    bool Function(Uri url)? refuse,
    int? bytesPerSecond,
    Duration delay = Duration.zero,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return LocalAudioServer._(
      server,
      body ?? silentWav(length),
      contentType ?? ContentType('audio', 'wav'),
      name,
      requiredHeaders,
      requireBrowserUserAgent,
      cutAfterBytes,
      refuse,
      bytesPerSecond,
      delay,
    );
  }

  final HttpServer _server;
  final Uint8List _body;
  final ContentType _contentType;
  final String _name;
  final Map<String, String> requiredHeaders;
  final bool requireBrowserUserAgent;
  final int? cutAfterBytes;
  final bool Function(Uri url)? refuse;
  final int? bytesPerSecond;
  final Duration delay;

  /// 前面排著的都送完是什麼時候（[bytesPerSecond]）。
  final _clock = Stopwatch()..start();
  Duration _free = Duration.zero;

  /// 收到的每個請求：方法、路徑、查詢字串、小寫 header 名稱對到值與回應的
  /// 狀態碼。開始回應時就記：限速時一個長的回應要送很久。
  final requests =
      <
        ({
          String method,
          String path,
          String query,
          Map<String, String> headers,
          int status,
        })
      >[];

  /// 音訊的網址；[query] 照原樣接在後面（例如假的簽名參數）。
  Uri url({String query = ''}) => Uri.parse(
    'http://127.0.0.1:${_server.port}/$_name${query.isEmpty ? '' : '?$query'}',
  );

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join(','));
    final response = request.response;
    var detached = false;
    var recorded = false;
    void record() {
      if (recorded) return;
      recorded = true;
      requests.add((
        method: request.method,
        path: request.uri.path,
        query: request.uri.query,
        headers: headers,
        status: response.statusCode,
      ));
    }

    try {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      final missing =
          requiredHeaders.entries.any(
            (e) => headers[e.key.toLowerCase()] != e.value,
          ) ||
          (requireBrowserUserAgent &&
              !(headers['user-agent'] ?? '').startsWith('Mozilla/'));
      if (missing || (refuse?.call(request.uri) ?? false)) {
        response.statusCode = HttpStatus.forbidden;
        return;
      }
      if (request.uri.path != '/$_name') {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      var start = 0;
      var end = _body.length - 1;
      final range = RegExp(r'^bytes=(\d*)-(\d*)$')
          .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
      if (range != null) {
        final from = int.tryParse(range[1]!);
        final to = int.tryParse(range[2]!);
        if (from != null) {
          start = from;
          if (to != null && to < end) end = to;
        } else if (to != null) {
          start = _body.length - to;
        }
        if (start > end || start >= _body.length) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes */${_body.length}',
          );
          return;
        }
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${_body.length}',
        );
      }
      response.headers
        ..contentType = _contentType
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..contentLength = end - start + 1;
      if (request.method == 'HEAD') return;
      final cut = cutAfterBytes;
      if (cut != null && end - start + 1 > cut) {
        // 照宣告的長度送出 header，傳到一半就關掉連線。
        final socket = await response.detachSocket();
        detached = true;
        socket.add(Uint8List.sublistView(_body, start, start + cut));
        await socket.flush().catchError((_) => null);
        socket.destroy();
        return;
      }
      if (bytesPerSecond case final rate?) {
        // 自己寫 socket，對方斷線才看得到，不會繼續佔著頻寬。
        response.persistentConnection = false;
        final socket = await response.detachSocket();
        detached = true;
        record();
        await _paced(socket, start, end + 1, rate).catchError((Object _) {});
        socket.destroy();
        return;
      }
      response.add(Uint8List.sublistView(_body, start, end + 1));
    } finally {
      record();
      // 播放器常常讀到一半就斷線；那不是錯誤。
      if (!detached) await response.close().catchError((_) => null);
    }
  }

  Future<void> _paced(Socket socket, int start, int end, int rate) async {
    const piece = 8 * 1024;
    for (var at = start; at < end; at += piece) {
      final to = at + piece < end ? at + piece : end;
      final now = _clock.elapsed;
      final from = _free > now ? _free : now;
      _free = from + Duration(microseconds: (to - at) * 1000000 ~/ rate);
      if (from > now) await Future<void>.delayed(from - now);
      socket.add(Uint8List.sublistView(_body, at, to));
      await socket.flush();
    }
  }
}

/// [length] 長的無聲 WAV：8 kHz、16 位元、單聲道 PCM。
Uint8List silentWav(Duration length) {
  const sampleRate = 8000;
  const bytesPerSample = 2;
  final dataLength = sampleRate * bytesPerSample * length.inSeconds;
  final bytes = ByteData(44 + dataLength);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      bytes.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  bytes.setUint32(4, 36 + dataLength, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little); // fmt chunk 長度
  bytes.setUint16(20, 1, Endian.little); // PCM
  bytes.setUint16(22, 1, Endian.little); // 單聲道
  bytes.setUint32(24, sampleRate, Endian.little);
  bytes.setUint32(28, sampleRate * bytesPerSample, Endian.little);
  bytes.setUint16(32, bytesPerSample, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  bytes.setUint32(40, dataLength, Endian.little);
  return bytes.buffer.asUint8List();
}
