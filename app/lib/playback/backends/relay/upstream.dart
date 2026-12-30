import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/playback/audio_backend.dart';

/// [Upstream] 等多久、試幾次；測試縮短它。
class RelayTimings {
  const RelayTimings({
    this.answer = const Duration(seconds: 5),
    this.retryEvery = const Duration(seconds: 1),
    this.giveUp = const Duration(seconds: 19),
    this.renewAgainAfter = const Duration(minutes: 1),
    this.awayEvery = const Duration(seconds: 2),
  });

  /// 連上並開始給資料、或給到一半又停住，最多等這麼久就換一條連線。
  /// 一般不到 1 秒就給（事實 F25）。
  final Duration answer;

  /// 連著失敗時隔多久再試；第一次失敗馬上再試（多半是閒置的連線被關了）。
  final Duration retryEvery;

  /// 這麼久一個位元組都沒拿到，就算這條串流壞了。
  final Duration giveUp;

  /// 因為壞掉而換過網址後，隔這麼久才能再因為壞掉換一次。
  final Duration renewAgainAfter;

  /// 沒有網路時隔多久再試。
  final Duration awayEvery;
}

/// CDN 上的一條串流：帶著它的 header 要某一段位元組，斷線就從斷的地方接著
/// 要，網址快過期或被拒絕就用 [RenewStream] 換一個新的、再從同一個位元組
/// 接著要。讀的人只看到一串不中斷的位元組。
///
/// 一個網址連不上先換備用的（[AudioStream.backupUrls]），都不行才向音源要新的。
/// 整個沒有網路時（[RenewStream] 丟 [NetworkAway]）不算這條串流壞了：一直試到
/// 網路回來或 [giveUp]。
///
/// 向音源要新網址有上限（太頻繁帳號會被風控）：同時只要一次；因為壞掉的
/// 每 [RelayTimings.renewAgainAfter] 一次、一條串流最多 [maxRenewals] 次；
/// 因為快過期的，要來的還是快過期（這台機器的時鐘不準）或要不到就不再要。
class Upstream {
  Upstream(
    this._stream, {
    required this._client,
    required this._now,
    this._renew,
    this._timings = const RelayTimings(),
    this._onEvent,
  }) : _ignoreExpiry = _stream.expiresSoon(_now());

  static const maxRenewals = 10;

  /// 一次連線最多跟幾次轉址。
  static const maxRedirects = 5;

  /// 一次最多向 CDN 要這麼多位元組，讀完接著要下一段（同一條連線）。B 站的
  /// Akamai（`upos-hz-mirrorakam`）對沒寫結尾的 `Range` 一律回 403，連
  /// 1.6 MB 的檔也是；寫了結尾的，166 MB 的檔一次要 60 MiB 給、61 MiB 不給
  /// （2026-12-29 實測）。取遠低於界線的大小，約 8 分鐘的音訊。
  static const mostAtOnce = 8 * 1024 * 1024;

  AudioStream _stream;

  /// 正在用 [_stream] 的哪個網址。
  late Uri _url = _stream.url;
  final HttpClient Function() _client;
  final DateTime Function() _now;
  final RenewStream? _renew;
  final RelayTimings _timings;

  /// 記一筆 log 用的一句話；不含網址與 header。
  final void Function(String message)? _onEvent;

  bool _ignoreExpiry;
  int _renewals = 0;
  DateTime? _renewedAt;
  Future<void>? _renewing;

  /// 整個檔的長度；換了網址也要一樣，不一樣就不是同一個檔。
  int? _length;

  /// 連著失敗幾次、多久沒拿到資料；拿到資料就歸零。同一條串流的讀取共用：
  /// 播放器等不及時會斷線重要，不能因此重新算。
  int _failures = 0;
  Stopwatch? _failing;

  /// 這條串流的網址被明白拒絕過，之後還沒拿到資料：伺服器有回應，就是有網路。
  bool _refused = false;

  /// 最近一次失敗是伺服器拒絕這個網址（[_deniedStatuses]），不是別的不能用。
  bool _denied = false;

  /// [_url] 連著失敗幾次。
  int _urlFailures = 0;

  /// 沒有網路；拿到資料就不是了。
  bool get isAway => _away;
  bool _away = false;

  /// 沒有網路時每試一輪叫一次。
  void Function()? onAway;

  AudioBackendError? _dead;
  DateTime? _diedAt;
  bool _released = false;

  /// 救不回來的原因；還好好的是 null。壞了一陣子才用到的話，網路可能已經
  /// 回來了，值得重開一次（[AudioBackendError.worthReopening]）。
  AudioBackendError? get dead {
    final dead = _dead;
    if (dead == null || dead.worthReopening) return dead;
    return _now().difference(_diedAt!) > const Duration(seconds: 10)
        ? AudioBackendError(dead.category, dead.detail)
        : dead;
  }

  /// 沒有聲音了，之後的等待由呼叫端負責：不再重試，正在讀的都丟
  /// [AudioBackendError.networkAway]。
  void giveUp() => _dead ??= const AudioBackendError.networkAway();

  /// 不再用它了：還在重試的讀取不再連線。
  void release() => _released = true;

  /// 讀 [first] 到 [last]（含；null 是到檔尾）。連上時先呼叫 [onHead]。救不
  /// 回來時丟 [AudioBackendError]，超出檔尾時丟 [PastTheEnd]。沒有網路時一直等；
  /// [waitWhileAway] 是 false 時改成丟 [AudioBackendError.networkAway]。
  Stream<List<int>> read(
    int first, {
    int? last,
    void Function(UpstreamHead head)? onHead,
    bool waitWhileAway = true,
  }) async* {
    var at = first;
    var end = last;
    while (end == null || at <= end) {
      if (_released) return;
      if (_dead case final dead?) throw dead;
      final stream = await _usable();
      final url = _url;
      _failing ??= Stopwatch()..start();
      HttpClientRequest? request;
      try {
        final asked = min(end ?? at + mostAtOnce - 1, at + mostAtOnce - 1);
        final response = await _get(
          stream,
          url,
          'bytes=$at-$asked',
          (opened) => request = opened,
        );
        if (_dead case final dead?) throw dead;
        final length = _checkHead(response, at, url);
        int? stop;
        var held = const <int>[];
        await for (var chunk in response.timeout(_timings.answer)) {
          if (chunk.isEmpty) continue;
          if (held.isNotEmpty) {
            chunk = [...held, ...chunk];
          }
          if (stop == null) {
            // 要兩個位元組才認得出 UTF-16；只要一個時就看那一個。
            if (at == 0 && chunk.length < 2 && min(asked, length - 1) > 0) {
              held = chunk;
              continue;
            }
            held = const [];
            // 先看內容能不能用，才記下長度、告訴播放器：清單的長度記下去，之後備用
            // 網址會被當成別的檔。
            if (at == 0 && _isText(chunk)) {
              throw const _Refused('it is a playlist', category: Unsupported());
            }
            _checkLength(length, url);
            final whole = end = min(end ?? length - 1, length - 1);
            // 不支援 Range 的伺服器一次給整個檔。
            stop = response.statusCode == HttpStatus.partialContent
                ? min(asked, whole)
                : whole;
            onHead?.call(
              UpstreamHead(length, response.headers.value('content-type')),
            );
            onHead = null;
          }
          _failures = _urlFailures = 0;
          _failing = null;
          _away = _refused = _denied = false;
          final wanted = min(chunk.length, stop - at + 1);
          at += wanted;
          yield wanted == chunk.length ? chunk : chunk.sublist(0, wanted);
          // 給多了才中斷；剛好給完就讓它自己結束，連線留給下一段。
          if (wanted < chunk.length) break;
        }
        if (stop == null || at <= stop) {
          throw const HttpException('closed early');
        }
      } on _Refused catch (refused) {
        request?.abort();
        _refused = true;
        _denied = refused.denied;
        if (!_nextUrl(stream, url, refused.reason)) {
          await _renewOrDie(stream, refused.reason, refused.category);
        }
      } on PastTheEnd {
        request?.abort();
        rethrow;
      } on AudioBackendError {
        request?.abort();
        rethrow;
      } on Exception catch (e) {
        request?.abort();
        // 例外的訊息常帶整個網址（HttpException.uri），只留型別。
        await _afterFailure(stream, url, e);
      }
      if (_away && !waitWhileAway) throw const AudioBackendError.networkAway();
    }
  }

  /// 整個檔的長度與型別；要不到時丟的同 [read]。
  Future<UpstreamHead> head() async {
    late UpstreamHead head;
    // 兩個位元組：清單要這麼多才認得出來（[_isText]）。
    await read(0, last: 1, onHead: (h) => head = h).drain<void>();
    return head;
  }

  /// 要 [url] 的 [range]。自己跟轉址，每一跳都先問 [AudioStream.allows]：只查
  /// 第一個的話，CDN 可以把 App 帶到插件沒宣告的主機。
  Future<HttpClientResponse> _get(
    AudioStream stream,
    Uri url,
    String range,
    void Function(HttpClientRequest request) onRequest,
  ) async {
    var target = url;
    for (var hop = 0; ; hop++) {
      if (!stream.allows(target)) {
        // 只寫主機：多半是音源的新 CDN，看得到才補得了。
        _onEvent?.call(
          'Blocked ${target.scheme}://${target.host}: '
          'not a declared media host',
        );
        throw const _Refused(
          'the media host is not declared',
          category: Unsupported(),
        );
      }
      final request = await _connect(target);
      onRequest(request);
      request.followRedirects = false;
      stream.headers.forEach(request.headers.set);
      request.headers.set(HttpHeaders.rangeHeader, range);
      final response = await request.close().timeout(_timings.answer);
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!_redirects.contains(response.statusCode) || location == null) {
        return response;
      }
      unawaited(response.listen(null, onError: (Object _) {}).cancel());
      final next = Uri.tryParse(location);
      if (hop == maxRedirects || next == null) {
        throw const _Refused('unusable redirects');
      }
      target = target.resolveUri(next);
    }
  }

  static const _redirects = {301, 302, 303, 307, 308};

  /// 網址本身被拒絕；其他 4xx 是這個檔或這個請求的問題。
  static const _deniedStatuses = {
    HttpStatus.unauthorized,
    HttpStatus.forbidden,
    HttpStatus.gone,
  };

  /// 音訊檔不會以這些位元組開頭；HLS（`#EXTM3U`）、DASH（`<?xml`、`<MPD`）與
  /// 其他文字清單會，前面可能有 BOM 或空白。播放器讀到清單會自己去連裡面的
  /// 網址，不經過這裡的檢查，所以不能交給它。不看 Content-Type：那是伺服器說的。
  static bool _isText(List<int> start) =>
      const {
        0x23,
        0x3c,
        0x5b,
        0xef,
        0x20,
        0x09,
        0x0a,
        0x0d,
        0xfe,
      }.contains(start.first) ||
      // UTF-16 的 BOM；MP3 與 AAC 也以 0xFF 開頭，第二個位元組不同。
      start.length > 1 && start[0] == 0xff && start[1] == 0xfe;

  Future<HttpClientRequest> _connect(Uri url) {
    final opening = _client().getUrl(url);
    return opening.timeout(
      _timings.answer,
      onTimeout: () {
        // 之後才連上的那條不要了。
        opening.then((late) => late.abort(), onError: (Object _) {}).ignore();
        throw TimeoutException('connecting');
      },
    );
  }

  /// 檢查回應是不是從 [at] 開始的那段，回傳它說的整個檔的長度；還沒看過內容，先
  /// 不記（[_checkLength]）。
  int _checkHead(HttpClientResponse response, int at, Uri url) {
    final int length;
    switch (response.statusCode) {
      case HttpStatus.partialContent:
        final range = RegExp(r'^bytes (\d+)-\d+/(\d+)$')
            .firstMatch(response.headers.value('content-range') ?? '');
        if (range == null || int.parse(range[1]!) != at) {
          throw const HttpException('wrong range');
        }
        length = int.parse(range[2]!);
      // 不支援 Range 的伺服器從頭給。
      case HttpStatus.ok when at == 0 && response.contentLength > 0:
        length = response.contentLength;
      case HttpStatus.requestedRangeNotSatisfiable:
        // 這個位置明明在檔裡：給的是別的、比較短的檔。
        if (_length case final known? when at < known) _otherFile(url);
        throw const PastTheEnd();
      case final status
          when status >= 400 &&
              status < 500 &&
              status != HttpStatus.requestTimeout &&
              status != HttpStatus.tooManyRequests:
        throw _Refused(
          'status $status',
          denied: _deniedStatuses.contains(status),
        );
      default:
        throw const HttpException('unusable status');
    }
    return length;
  }

  /// 記下長度；和之前的不一樣就不是同一個檔。
  void _checkLength(int length, Uri url) {
    if (_length != null && _length != length) _otherFile(url);
    _length = length;
  }

  /// [url] 給的不是同一個檔，接不下去：備用的就換下一個網址。
  Never _otherFile(Uri url) => url == _stream.url
      ? _dieChanged()
      : throw const _Refused('the backup is another file');

  /// 現在可以用的串流：快過期的先換。
  Future<AudioStream> _usable() async {
    final stream = _stream;
    if (_renew == null ||
        _away ||
        _ignoreExpiry ||
        !stream.expiresSoon(_now())) {
      return stream;
    }
    try {
      await _replace(stream, 'it is about to expire');
    } on AudioBackendError {
      rethrow;
    } on NetworkAway {
      _wentAway();
    } on Object catch (e) {
      // 換不到就先用舊的試；真的過期了 CDN 會拒絕。
      _ignoreExpiry = true;
      _onEvent?.call('Renewing the stream failed: ${e.runtimeType}');
    }
    return _stream;
  }

  Future<void> _afterFailure(AudioStream used, Uri url, Exception e) async {
    if (_dead case final dead?) throw dead;
    final reason = '${e.runtimeType}';
    _denied = false;
    _failures++;
    if (url == _url) _urlFailures++;
    // 至少試三次：App 在背景被凍結時，時間過了但其實沒試過。
    if (_failures >= 3 &&
        (_failing?.elapsed ?? Duration.zero) >= _timings.giveUp) {
      _die(
        AudioBackendError(
          const NetworkError(),
          'no data: $reason',
          worthReopening: false,
        ),
      );
    }
    // 第一次失敗多半是閒置的連線被關了，同一個網址馬上再試；沒回應的已經等過了，
    // 沒有網路時每個網址一輪試一次。
    final again = _urlFailures < 2 && !_away;
    if (again && (e is! TimeoutException || used.backupUrls.isEmpty)) return;
    if (_nextUrl(used, url, reason)) return;
    if (_mayRenew && identical(_stream, used)) {
      await _renewOrDie(used, reason);
    } else {
      _restartUrls(used);
      await Future<void>.delayed(_timings.retryEvery);
    }
  }

  /// [url] 不能用：換成 [used] 的下一個網址，已經有人換過就用那個。沒有下一個時
  /// 回傳 false。
  bool _nextUrl(AudioStream used, Uri url, String reason) {
    if (!identical(_stream, used) || _url != url) return true;
    // 重複的只算一個，照順序往下走，一輪一定會走完。
    final urls = {used.url, ...used.backupUrls}.toList();
    final next = urls.indexOf(url) + 1;
    if (next == urls.length) return false;
    _url = urls[next];
    _urlFailures = 0;
    if (!_away) _onEvent?.call('Switching to a backup URL: $reason');
    return true;
  }

  /// 每個網址都試過了：下一輪從 [used] 的主網址開始。
  void _restartUrls(AudioStream used) {
    if (!identical(_stream, used)) return;
    _url = used.url;
    // 剛試過一輪，不用再馬上重試。
    _urlFailures = 1;
  }

  /// 沒有網路：這段時間不算串流壞掉。
  void _wentAway() {
    _away = true;
    _failures = 0;
    _failing = null;
    onAway?.call();
  }

  bool get _mayRenew {
    if (_renew == null || _renewals >= maxRenewals) return false;
    final last = _renewedAt;
    return last == null ||
        _now().difference(last).abs() >= _timings.renewAgainAfter;
  }

  /// [used] 不能用了：換一個新的網址；已經有人換過就用那個。不能再換時算
  /// 這條串流壞了。
  Future<void> _renewOrDie(
    AudioStream used,
    String reason, [
    AppError category = const NetworkError(),
  ]) async {
    if (!identical(_stream, used)) return;
    final lastRenewal = _renewedAt;
    final first = _renewing == null;
    if (first) {
      if (!_mayRenew) {
        _die(
          AudioBackendError(
            _denied && used.blockedIfRefused ? const SourceBlocked() : category,
            reason,
            worthReopening: false,
            refused: _refused,
          ),
        );
      }
      _renewals++;
      _renewedAt = _now();
    }
    try {
      await _replace(used, reason);
    } on AudioBackendError {
      rethrow;
    } on NetworkAway {
      // 沒問音源，不算換過。
      if (first) {
        _renewals--;
        _renewedAt = lastRenewal;
      }
      _wentAway();
      _restartUrls(used);
      await Future<void>.delayed(_timings.awayEvery);
    } on NetworkError {
      // 現在連不上；照一般的失敗再試。
      _restartUrls(used);
      await Future<void>.delayed(_timings.retryEvery);
    } on AppError catch (e) {
      _die(
        AudioBackendError(
          e,
          'renewing the stream failed',
          worthReopening: false,
        ),
      );
    } on Exception catch (e) {
      _die(
        AudioBackendError(
          const ParseFailure(),
          'renewing the stream failed: ${e.runtimeType}',
          worthReopening: false,
        ),
      );
    }
  }

  /// 向音源要新的網址換掉 [used]；同時只要一次，其他人等同一次。
  Future<void> _replace(AudioStream used, String reason) {
    if (!identical(_stream, used)) return Future.value();
    return _renewing ??= () async {
      try {
        if (!_away) _onEvent?.call('Renewing the stream: $reason');
        final fresh = await _renew!(refused: _refused, denied: _denied);
        if (fresh.segmentBase != used.segmentBase) _dieChanged();
        _ignoreExpiry = fresh.expiresSoon(_now());
        _stream = fresh;
        _url = fresh.url;
        _refused = _denied = false;
        _urlFailures = 0;
      } finally {
        _renewing = null;
      }
    }();
  }

  /// 換來的不是同一個檔（例如換了音質）：接不下去，從頭開一次就好。
  Never _dieChanged() => _die(
    const AudioBackendError(
      NetworkError(),
      'the renewed stream is a different file',
    ),
  );

  Never _die(AudioBackendError error) {
    _dead ??= error;
    _diedAt ??= _now();
    throw error;
  }
}

/// 串流的長度與 Content-Type。
class UpstreamHead {
  const UpstreamHead(this.length, this.contentType);

  final int length;
  final String? contentType;
}

/// 要的位置超過檔尾。
class PastTheEnd implements Exception {
  const PastTheEnd();
}

/// 這個網址重試沒用，換網址才有用：CDN 明白拒絕（403 是網址失效），或備用網址
/// 給的不是同一個檔，或連過去不安全（[category] 是 [Unsupported]）。
class _Refused implements Exception {
  const _Refused(
    this.reason, {
    this.category = const NetworkError(),
    this.denied = false,
  });

  final String reason;
  final AppError category;

  /// 伺服器拒絕這個網址（[Upstream._deniedStatuses]）。
  final bool denied;
}
