import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';
import 'package:fmp/playback/backends/relay/hls_playlist.dart';
import 'package:fmp/playback/backends/relay/upstream.dart';

/// 本機的轉送伺服器：播放器連它，它照播放器要的位置向 CDN 要（[Upstream]），
/// 所以網址過期、連線中斷、CDN 要的 header 都不關播放器的事。
///
/// 給播放器的是同一個檔，支援 Range。[hls] 時（Apple 平台）有
/// [AudioStream.segmentBase] 的串流改給 HLS 清單與一段一段的 fMP4：AVPlayer
/// 播單檔 fragmented MP4 要先掃過整個檔才知道長度（事實 M14、M16、ADR 0040）。
///
/// 只聽 127.0.0.1、埠由系統挑，第一次用到才開。只認 [open] 發出的路徑（帶
/// 一段隨機權杖），其他一律 404，同機的其他程式猜不到。播放器讀多少才向 CDN
/// 要多少，不整條讀進記憶體。
class StreamRelay {
  StreamRelay({
    required this.hls,
    this._now = DateTime.now,
    this._timings = const RelayTimings(),
    this._onEvent,
  });

  final bool hls;
  final DateTime Function() _now;
  final RelayTimings _timings;

  /// 記一筆 log 用的一句話；不含網址與 header。
  final void Function(String message)? _onEvent;

  final _random = Random.secure();
  final _served = <String, RelayedStream>{};
  HttpServer? _server;
  Future<bool>? _listening;
  int _port = 0;
  HttpClient? _client;
  late final String _pingToken = _token();

  HttpClient get _http => _client ??= HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = _timings.answer;

  /// 開始轉送 [stream]；不要了要 [RelayedStream.release]。用 HLS 時先抓索引，
  /// 抓不到（或沒有網路）就丟 [AudioBackendError]。
  Future<RelayedStream> open(AudioStream stream, {RenewStream? renew}) async {
    await listen();
    final upstream = Upstream(
      stream,
      client: () => _http,
      now: _now,
      renew: renew,
      timings: _timings,
      onEvent: _onEvent,
    );
    List<MediaSegment>? segments;
    if (stream.segmentBase case final base? when hls) {
      // 索引通常緊接在開頭的 init 後面：從 0 一起要，才看得到檔頭是不是清單
      // （[Upstream.read]），不是的話還來得及換備用網址。
      final from = base.index.first <= _headAtMost ? 0 : base.index.first;
      final head = BytesBuilder(copy: false);
      await upstream
          .read(from, last: base.index.last, waitWhileAway: false)
          .forEach(head.add);
      try {
        segments = readSegmentIndex(
          Uint8List.sublistView(head.takeBytes(), base.index.first - from),
          indexOffset: base.index.first,
        );
      } on FormatException catch (e) {
        _onEvent?.call('Playing the stream without HLS: ${e.message}');
      }
    }
    final token = _token();
    final path = stream.url.path;
    final dot = path.lastIndexOf('.');
    final extension = dot > path.lastIndexOf('/') ? path.substring(dot) : '';
    return _served[token] = RelayedStream._(
      this,
      token,
      upstream,
      segments == null ? 'audio$extension' : _playlistName,
      segments,
      stream.segmentBase?.initialization,
    );
  }

  /// 索引在這個位置之前時，連檔頭一起要。
  static const _headAtMost = 64 * 1024;

  static const _playlistName = 'index.m3u8';
  static const _initializationName = 'init.mp4';

  String _token() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  /// 確定伺服器真的在聽，沒開就開。iOS 凍結背景的 App 時會收走監聽的
  /// socket，之後不報錯也不再收連線，所以要連一次才知道；死了就在同一個埠
  /// 重開，發出去的網址照樣能用。埠被別人拿走時換一個埠，回傳 false：之前
  /// 發出去的網址都不能用了。
  ///
  /// 探活到一半又有人叫時共用同一次：各查各的話，晚回來的那次會把剛重開好
  /// 的當成死的換掉，原本的埠被沒人用的那個佔著。
  Future<bool> listen() =>
      _listening ??= _listen().whenComplete(() => _listening = null);

  Future<bool> _listen() async {
    final server = _server;
    if (server == null) {
      await _start(0);
      return true;
    }
    if (await _answers(_port)) return true;
    _server = null;
    _onEvent?.call('The local relay stopped listening; opening it again');
    unawaited(server.close(force: true).catchError((Object _) {}));
    // 向 CDN 的連線多半也一起死了。
    _client?.close(force: true);
    _client = null;
    try {
      await _start(_port);
      return true;
    } on SocketException {
      await _start(0);
      return false;
    }
  }

  Future<void> _start(int port) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    server.listen(
      (request) => unawaited(_handle(request)),
      onError: (Object _) {},
    );
    _server = server;
    _port = server.port;
  }

  /// 自己連一次。用 [Socket]，不受 `http_proxy` 影響。
  Future<bool> _answers(int port) async {
    const patience = Duration(seconds: 1);
    Socket? socket;
    try {
      socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: patience,
      );
      socket.write(
        'GET /$_pingToken HTTP/1.1\r\nHost: localhost\r\n'
        'Connection: close\r\n\r\n',
      );
      return await socket.any((_) => true).timeout(patience);
    } on Exception {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.pathSegments;
    final served = path.length == 2 ? _served[path.first] : null;
    try {
      if (path.length == 1 && path.single == _pingToken) {
        response.statusCode = HttpStatus.noContent;
      } else if (served == null) {
        response.statusCode = HttpStatus.notFound;
      } else {
        await _serve(served, path.last, request);
        // 自己關了 socket 的（[_pump]）。
        if (served._segments == null &&
            response.statusCode < HttpStatus.badRequest &&
            request.method != 'HEAD') {
          return;
        }
      }
      await response.close();
    } on AudioBackendError catch (error) {
      // 不回也不斷線：回錯誤的話 AVPlayer 會把前面那段當成整首、當作播完，
      // 還會接到預載的下一首。[release] 時才關。
      served!._hold(() => response.deadline = Duration.zero);
      served._broke(error);
    } on Object {
      // 播放器讀到一半走掉（換曲、拖動）不是錯誤。
      response.deadline = Duration.zero;
    }
  }

  Future<void> _serve(
    RelayedStream served,
    String file,
    HttpRequest request,
  ) async {
    final response = request.response;
    final segments = served._segments;
    if (segments == null) {
      if (file != served._file) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      return _serveFile(served, request);
    }
    if (file == _playlistName) {
      final body = served._playlist ??= utf8.encode(
        hlsPlaylist(
          initialization: _initializationName,
          segments: [
            for (final (i, s) in segments.indexed)
              (uri: '$i.m4s', duration: s.duration),
          ],
        ),
      );
      response.headers
        ..contentType = ContentType('application', 'vnd.apple.mpegurl')
        ..contentLength = body.length;
      if (request.method != 'HEAD') response.add(body);
      return;
    }
    final index = file.endsWith('.m4s')
        ? int.tryParse(file.substring(0, file.length - 4))
        : null;
    final range = file == _initializationName
        ? served._initialization
        : index != null && index >= 0 && index < segments.length
        ? segments[index].range
        : null;
    if (range == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    response.headers
      ..contentType = ContentType('audio', 'mp4')
      ..contentLength = range.length;
    if (request.method == 'HEAD') return;
    // 一段只有幾秒，播放器走了也不過多抓這一段。
    final bytes = served._upstream.read(range.first, last: range.last);
    await for (final chunk in bytes) {
      response.add(chunk);
      await response.flush();
    }
  }

  /// 整個檔，照 `Range` 給一段（RFC 9110 §14）。
  Future<void> _serveFile(RelayedStream served, HttpRequest request) async {
    final upstream = served._upstream;
    final response = request.response;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    final asked = RegExp(r'^bytes=(\d*)-(\d*)$')
        .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
    var first = int.tryParse(asked?[1] ?? '');
    var last = int.tryParse(asked?[2] ?? '');
    if (first == null && last != null) {
      // 最後幾個位元組。
      first = max(0, (await upstream.head()).length - last);
      last = null;
    }
    final partial = first != null;
    final from = first ?? 0;
    void onHead(UpstreamHead head) {
      final to = min(last ?? head.length - 1, head.length - 1);
      if (partial) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $from-$to/${head.length}',
        );
      }
      if (head.contentType case final type?) {
        response.headers.set(HttpHeaders.contentTypeHeader, type);
      }
      response.contentLength = to - from + 1;
    }

    try {
      if (request.method == 'HEAD') {
        onHead(await upstream.head());
        return;
      }
      final bytes = StreamIterator(
        upstream.read(from, last: last, onHead: onHead),
      );
      if (await bytes.moveNext()) await _pump(served, bytes, response);
    } on PastTheEnd {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
    }
  }

  /// 把 [bytes] 給播放器：收下一塊才讀下一塊，走了（換曲、拖動）馬上停。
  ///
  /// 直接用 socket：dart:io 的 [HttpResponse] 在對方斷線後照樣收資料、不報
  /// 錯，十幾小時的長片會一路抓到檔尾。
  static Future<void> _pump(
    RelayedStream served,
    StreamIterator<List<int>> bytes,
    HttpResponse response,
  ) async {
    response.headers.set(HttpHeaders.connectionHeader, 'close');
    final socket = await response.detachSocket();
    final gone = Completer<void>();
    void leave([Object? _]) {
      if (!gone.isCompleted) gone.complete();
    }

    socket.listen((_) {}, onDone: leave, onError: leave);
    unawaited(socket.done.then(leave, onError: leave));
    var held = false;
    try {
      do {
        socket.add(bytes.current);
        await Future.any([socket.flush(), gone.future]);
        if (gone.isCompleted) return;
      } while (await bytes.moveNext());
    } on AudioBackendError catch (error) {
      held = true;
      served._hold(socket.destroy);
      served._broke(error);
    } finally {
      unawaited(bytes.cancel());
      if (!held) {
        // 送完才關，不是切斷。
        await socket.close().catchError((Object _) {});
        socket.destroy();
      }
    }
  }

  /// 像 iOS 那樣收走監聽的 socket。
  @visibleForTesting
  Future<void> breakForTest() => _server!.close(force: true);

  /// 關掉伺服器與所有連線；之後不能再用。
  Future<void> close() async {
    for (final served in [..._served.values]) {
      served.release();
    }
    _client?.close(force: true);
    // 正在重開的話等它開完再關，不然關完它又開一個。
    await _listening;
    await _server?.close(force: true);
    _server = null;
  }
}

/// [StreamRelay] 上的一條串流。
class RelayedStream {
  RelayedStream._(
    this._relay,
    this._token,
    this._upstream,
    this._file,
    this._segments,
    this._initialization,
  );

  final StreamRelay _relay;
  final String _token;
  final Upstream _upstream;
  final String _file;
  final List<MediaSegment>? _segments;
  final ByteRange? _initialization;
  Uint8List? _playlist;

  /// 關掉還掛著的連線。
  final _held = <void Function()>[];
  final _broken = Completer<AudioBackendError>();

  /// 給播放器的本機網址。
  Uri get url => Uri(
    scheme: 'http',
    host: InternetAddress.loopbackIPv4.address,
    port: _relay._port,
    pathSegments: [_token, _file],
  );

  /// 索引寫的長度；沒有索引時是 null，由播放器自己量。
  late final Duration? duration = _segments?.fold<Duration>(
    Duration.zero,
    (sum, s) => sum + s.duration,
  );

  /// 播放器要的資料拿不到了時完成。已經緩衝的還能播。
  Future<AudioBackendError> get broken => _broken.future;

  /// 拿不到資料的原因；還好好的是 null。
  AudioBackendError? get error => _upstream.dead;

  /// 沒有網路時每試一輪叫一次；還有緩衝的能播就讓它繼續試。
  set onAway(void Function() onAway) => _upstream.onAway = onAway;

  /// 現在沒有網路，正在等它回來。
  bool get isAway => _upstream.isAway;

  /// 不等網路了：停止重試，掛著的連線不斷（斷了播放器會當成播完）。
  void giveUp() => _upstream.giveUp();

  void _broke(AudioBackendError error) {
    if (!_broken.isCompleted) _broken.complete(error);
  }

  void _hold(void Function() hangUp) {
    if (_relay._served.containsKey(_token)) {
      _held.add(hangUp);
    } else {
      hangUp();
    }
  }

  /// 不再轉送它，關掉還掛著的連線。
  void release() {
    _relay._served.remove(_token);
    _upstream.release();
    for (final hangUp in _held) {
      hangUp();
    }
    _held.clear();
  }
}
