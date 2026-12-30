import 'package:fmp/core/host_patterns.dart';

/// 串流（`GLOSSARY.md`）：插件為一首曲目解析出的音訊網址，可以直接播放，
/// 會過期。類別不叫 `Stream`，免得和 `dart:async` 的 `Stream` 撞名。
///
/// 欄位命名參考 Spotube 插件的音訊來源（`url`、`codec`、`bitrate`）。
class AudioStream {
  const AudioStream({
    required this.url,
    this.backupUrls = const [],
    this.headers = const {},
    this.expiresAt,
    this.codec,
    this.bitrate,
    this.segmentBase,
    this.mediaHosts,
    this.blockedIfRefused = false,
  });

  /// 簽名過的網址：顯示與寫 log 前要經過遮蔽函式。
  final Uri url;

  /// 同一個檔案的其他網址，依優先順序：[url] 連不上時換著用。header 與有效期
  /// 和 [url] 共用。
  final List<Uri> backupUrls;

  /// 播放時請求 [url] 與 [backupUrls] 要帶的 header。
  final Map<String, String> headers;

  /// 網址失效的時間（UTC）；插件不知道時是 null。
  final DateTime? expiresAt;

  /// RFC 6381 的 codec 字串，例如 AAC-LC 的 `mp4a.40.2`。
  final String? codec;

  /// 位元率（bit/s）。
  final int? bitrate;

  /// 串流是單檔 fragmented MP4 時，它的 init 與 sidx 在哪（ADR 0040）；插件
  /// 不知道時是 null。
  final SegmentBase? segmentBase;

  /// 這條串流的網址與轉址可以連到哪；null 是只能連 [url] 與 [backupUrls]
  /// 本身，不跟轉址。
  final MediaHosts? mediaHosts;

  /// 上一條網址剛被媒體伺服器拒絕，這條是換來的：再被拒絕，就是整個音源被擋，不是
  /// 這一首的問題。
  final bool blockedIfRefused;

  /// 可以連 [target] 嗎：第一次連線與每一次轉址都要問。
  bool allows(Uri target) =>
      mediaHosts?.allows(target) ??
      (target == url || backupUrls.contains(target));

  /// 離過期不到 [refreshBeforeExpiry]：要先向音源換新的再用（architecture
  /// 〈快取〉）。不知道有效期的都不算。
  bool expiresSoon(DateTime now) {
    final expiresAt = this.expiresAt;
    return expiresAt != null && expiresAt.difference(now) < refreshBeforeExpiry;
  }

  /// 內容一樣的另一個物件：音訊後端以物件身分認串流，同一個網址再播一次要
  /// 給新的。
  AudioStream copy() => AudioStream(
    url: url,
    backupUrls: backupUrls,
    headers: headers,
    expiresAt: expiresAt,
    codec: codec,
    bitrate: bitrate,
    segmentBase: segmentBase,
    mediaHosts: mediaHosts,
    blockedIfRefused: blockedIfRefused,
  );

  @override
  bool operator ==(Object other) =>
      other is AudioStream &&
      other.url == url &&
      _sameUrls(other.backupUrls, backupUrls) &&
      _sameHeaders(other.headers, headers) &&
      other.expiresAt == expiresAt &&
      other.codec == codec &&
      other.bitrate == bitrate &&
      other.segmentBase == segmentBase &&
      other.mediaHosts == mediaHosts &&
      other.blockedIfRefused == blockedIfRefused;

  static bool _sameUrls(List<Uri> a, List<Uri> b) =>
      a.length == b.length && a.indexed.every((e) => b[e.$1] == e.$2);

  static bool _sameHeaders(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  @override
  int get hashCode => Object.hash(
    url,
    Object.hashAll(backupUrls),
    Object.hashAllUnordered(headers.entries.map((e) => (e.key, e.value))),
    expiresAt,
    codec,
    bitrate,
    segmentBase,
    mediaHosts,
    blockedIfRefused,
  );

  /// 不印網址與 header：網址是簽名過的，這裡不知道呼叫端會不會先遮。
  @override
  String toString() => 'AudioStream(expiresAt: $expiresAt, $codec, $bitrate)';
}

/// 媒體可以連到哪些主機：插件宣告的 [hosts]，只收 https、不收網址裡的帳密，任何
/// 連接埠都行（B 站的 PCDN 不用 443）。
class MediaHosts {
  const MediaHosts(this.hosts, {this.loopback = false});

  final HostPatterns hosts;

  /// 也收 `http://127.0.0.1`：只給測試的假 CDN 用。
  final bool loopback;

  bool allows(Uri url) =>
      url.userInfo.isEmpty &&
      (url.isScheme('https') && hosts.matches(url.host) ||
          loopback && url.isScheme('http') && url.host == '127.0.0.1');

  @override
  bool operator ==(Object other) =>
      other is MediaHosts && other.hosts == hosts && other.loopback == loopback;

  @override
  int get hashCode => Object.hash(hosts, loopback);
}

/// 要用串流網址前，離過期不到這麼久就先換新的（architecture〈快取〉）。
const refreshBeforeExpiry = Duration(minutes: 2);

/// 單檔 fragmented MP4 的索引位置，命名照 MPEG-DASH 的 `SegmentBase`
/// （`Initialization@range`、`@indexRange`；ADR 0040）。
class SegmentBase {
  const SegmentBase({required this.initialization, required this.index});

  /// ftyp 與 moov 所在的位元組範圍。
  final ByteRange initialization;

  /// sidx 所在的位元組範圍。
  final ByteRange index;

  @override
  bool operator ==(Object other) =>
      other is SegmentBase &&
      other.initialization == initialization &&
      other.index == index;

  @override
  int get hashCode => Object.hash(initialization, index);

  @override
  String toString() => 'SegmentBase($initialization, index: $index)';
}

/// 含頭尾的位元組範圍，同 HTTP 的 `Range: bytes=<first>-<last>`。
class ByteRange {
  const ByteRange(this.first, this.last)
    : assert(first >= 0 && last >= first, 'not a byte range: $first-$last');

  /// `"<first>-<last>"`（DASH 與 HTTP 的寫法）。格式不對或範圍不合理時丟
  /// [FormatException]。
  factory ByteRange.parse(String text) {
    final match = RegExp(r'^(\d+)-(\d+)$').firstMatch(text);
    final first = int.tryParse(match?[1] ?? '');
    final last = int.tryParse(match?[2] ?? '');
    if (first == null || last == null || last < first) {
      throw FormatException('not a byte range: $text');
    }
    return ByteRange(first, last);
  }

  final int first;
  final int last;

  int get length => last - first + 1;

  @override
  bool operator ==(Object other) =>
      other is ByteRange && other.first == first && other.last == last;

  @override
  int get hashCode => Object.hash(first, last);

  @override
  String toString() => '$first-$last';
}
