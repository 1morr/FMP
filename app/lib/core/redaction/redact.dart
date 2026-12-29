import 'package:fmp/core/redaction/redaction_rules.dart';

/// 遮蔽後的值。
const mask = '***';

/// App 唯一的遮蔽函式（brief〈錯誤、log 與診斷〉）：log 寫入前一律經過它，之後的 fixture
/// 錄製與匯出診斷也用它。
///
/// 只用通用的命名慣例判斷，不列音源專屬的名稱或網域（ADR 0038：宿主不含
/// 音源專屬的邏輯）；Cookie 整段遮，所以音源的 cookie 名稱不必列。寧可多遮
/// 也不漏：解析不了的地方往多遮的方向走。對已遮過的文字再呼叫一次結果不變。
///
/// 音源專屬的由插件宣告：[rules] 在通用的之後套，只會多遮。
String redact(String text, [Iterable<RedactionRules> rules = const []]) =>
    rules.fold(_redactCommon(text), (text, rules) => rules.apply(text));

String _redactCommon(String text) => redactAssignments(
  redactJsonMembers(text, _isSensitiveName)
      .replaceAllMapped(_url, (m) => _redactSignedUrl(m[0]!))
      .replaceAllMapped(_colonPair, (m) => '${m[1]}${m[2]}$mask'),
  _isSensitiveName,
).replaceAllMapped(_bearer, (m) => '${m[1]}$mask');

/// 名稱解開後的樣子，比對名稱前先過它：JSON 的 `\u0044` 與網址的 `%44` 都是同一個
/// 字，包了好幾層也一樣。只解 ASCII，要比對的名稱都是。
String decodeName(String raw) {
  if (!raw.contains(RegExp(r'[\\%]'))) return raw;
  var name = raw;
  for (;;) {
    final next = name.replaceAllMapped(
      _encodedChar,
      (m) => String.fromCharCode(int.parse(m[1] ?? m[2]!, radix: 16)),
    );
    if (next == name) return name;
    name = next;
  }
}

final _encodedChar = RegExp(
  r'\\{1,31}u00([0-7][0-9a-f])|%([0-7][0-9a-f])',
  caseSensitive: false,
);

/// 網址裡的斜線，含 JSON 跳脫的 `\/`、`\u002F`；包了好幾層時反斜線不只一個。
const urlSlash = r'(?:\\{0,31}/|\\{1,31}u002[Ff])';

/// JSON 跳脫的一個字，但不是分隔參數的 `&`。
const _escaped = r'\\{1,31}u(?!0026)[0-9a-fA-F]{4}';

/// 名稱以這些字結尾（不分大小寫）就視為敏感：`token` 涵蓋 `access_token`、
/// `X-Csrf-Token`，`cookie` 涵蓋 `Set-Cookie`，`sid` 涵蓋 `SAPISID`。不放
/// `sign`：`design`、`assign` 這類一般英文也以它結尾（網址的簽名參數另外看
/// [_signatureNameEndings]）。
const _sensitiveNameEndings = [
  'token',
  'secret',
  'password',
  'passwd',
  'apikey',
  'api_key',
  'api-key',
  'access_key',
  'accesskey',
  'csrf',
  'cookie',
  'cookies',
  'authorization',
  'auth',
  'session',
  'sessionid',
  'sessid',
  'sid',
  'hmac',
  'sig',
  'signature',
];

/// [_sensitiveNameEndings] 合成的樣式片段，給只比對敏感名稱的 regex 用。
/// 樣式只比對敏感名稱，不敏感的 `名稱:`、`鍵=值` 就不會吃掉後面的文字。
final _sensitiveName =
    '[\\w.-]*(?:${_sensitiveNameEndings.map(RegExp.escape).join('|')})';

bool _isSensitiveName(String name) {
  final lower = name.toLowerCase();
  return _sensitiveNameEndings.any(lower.endsWith);
}

/// 敏感名稱的 `名稱: 值`：header 行，或印出來的 Map（`{a: 1, b: 2}`，鍵可以帶
/// 單引號）。雙引號的鍵是 JSON，由 [redactJsonMembers] 處理。值到
/// 行尾為止；Map 裡到下一個 `, 鍵:` 或右括號為止。
final _colonPair = RegExp(
  '(?<![\\w-])($_sensitiveName)(?![\\w.-])'
  r"""('?[ \t]*:[ \t]*)[^\r\n]*?(?=, '?[\w-]+'?: |[)\]}]|\r|\n|$)""",
  caseSensitive: false,
);

/// 遮掉 `鍵=值` 裡名稱符合 [sensitive] 的值：query、form body、cookie 字串，等號
/// 兩側可以有空白。帶引號的值到收尾的引號；沒引號的值到 `&`、`;`、`#`、空白、
/// 引號、逗號、右括號或反斜線（JSON 跳脫的 `\u0026`）為止；`Bearer 值` 算同一個值。
///
/// 名稱不合的只略過名稱、不略過值：值裡可能還有別的 `鍵=值`。
String redactAssignments(String text, bool Function(String name) sensitive) {
  final out = StringBuffer();
  var copied = 0;
  for (final m in _equals.allMatches(text)) {
    if (m.start < copied) continue;
    final raw = _nameBefore(text, m.start, copied);
    if (raw.isEmpty) continue;
    if (!sensitive(_lastName.stringMatch(decodeName(raw)) ?? '')) continue;
    var start = m.end;
    while (start < text.length && text[start].trim().isEmpty) {
      start++;
    }
    final value = _assigned.matchAsPrefix(text, start);
    if (value == null) continue;
    final quote = value[0]!.startsWith(RegExp('["\']')) ? value[0]![0] : '';
    out
      ..write(text.substring(copied, start))
      ..write('$quote$mask$quote');
    copied = value.end;
  }
  if (copied == 0) return text;
  return (out..write(text.substring(copied))).toString();
}

/// 結束在 [end] 的名稱，略過等號前的空白；不往 [limit] 之前找。逐字往回走：用樣式
/// 從頭比對的話，長文字會很慢。
String _nameBefore(String text, int end, int limit) {
  while (end > limit && text[end - 1].trim().isEmpty) {
    end--;
  }
  var start = end;
  while (start > limit) {
    if (_nameChar.hasMatch(text[start - 1])) {
      start--;
    } else if (text[start - 1] == r'\' &&
        _escapedTail.matchAsPrefix(text, start) != null) {
      while (start > limit && text[start - 1] == r'\') {
        start--;
      }
    } else {
      break;
    }
  }
  return text.substring(start, end);
}

final _nameChar = RegExp(r'[\w.%-]');
final _escapedTail = RegExp('u(?!0026)[0-9a-fA-F]{4}');
final _lastName = RegExp(r'[\w.-]+$');
final _assigned = RegExp(
  '''"[^"\\r\\n]*"|'[^'\\r\\n]*'|(?:$_valueChar*bearer\\s+)*$_valueChar+''',
  caseSensitive: false,
);
const _valueChar = '''(?:[^&;#\\\\\\s"'<>,)\\]}]|$_escaped)''';

/// 沒有 header 名稱的 bearer token。少於 8 個字元的不算，避免吃掉一般英文。
final _bearer = RegExp(r'\b(bearer\s+)[\w.~+/=-]{8,}', caseSensitive: false);

/// JSON 成員的鍵與冒號。包在字串裡的 JSON，引號前有反斜線（第 1 組，第 n 層是
/// 2ⁿ−1 個），收尾的引號要一樣多。值由 [_jsonValueEnd] 手動掃，跳脫的引號才不會
/// 提早結束（用「分組＋重複」的樣式，很長的值會讓 regex 堆疊溢位）。
final _jsonKey = RegExp(
  r'(?<!\\)(\\*)"((?:[^"\\\r\n]|\\+(?!["\\])){1,128})\1"\s*:\s*',
);

/// 遮掉名稱符合 [sensitive] 的 JSON 成員的值。
String redactJsonMembers(String text, bool Function(String name) sensitive) {
  final out = StringBuffer();
  var copied = 0;
  for (final m in _jsonKey.allMatches(text)) {
    if (m.start < copied || !sensitive(decodeName(m[2]!))) continue;
    final escape = m[1]!;
    final end = _jsonValueEnd(text, m.end, escape.length);
    if (end == m.end) continue;
    // 不論原本是什麼型別都寫成字串，遮過的 JSON 仍然可以解析。
    out
      ..write(text.substring(copied, m.end))
      ..write('$escape"$mask$escape"');
    copied = end;
  }
  if (copied == 0) return text;
  return (out..write(text.substring(copied))).toString();
}

/// 從 [start] 起的 JSON 值在哪裡結束；這一層的引號前有 [level] 個反斜線。字串到
/// 收尾的引號之後，陣列與物件到對應的右括號之後（略過字串裡的括號），其他值到
/// `,`、`}`、`]`、空白或外層字串的結尾。沒有收尾就到外層字串或文字的結尾，往多遮
/// 的方向走。
int _jsonValueEnd(String text, int start, int level) {
  var depth = 0;
  var inString = false;
  for (var i = start; i < text.length; i++) {
    var slashes = 0;
    while (i < text.length && text[i] == r'\') {
      slashes++;
      i++;
    }
    if (i == text.length) return i;
    final c = text[i];
    if (c == '"') {
      // 比這一層少：外層的字串結束了。多的時候，扣掉成對的跳脫反斜線才是收尾。
      if (slashes < level) return i - slashes;
      if (inString && (slashes - level) % (2 * (level + 1)) != 0) continue;
      inString = !inString;
      if (!inString && depth == 0) return i + 1;
    } else if (inString) {
      continue;
    } else if (c == '[' || c == '{') {
      depth++;
    } else if (depth == 0 && ',}] \t\r\n'.contains(c)) {
      return i - slashes;
    } else if (c == ']' || c == '}') {
      depth--;
      if (depth == 0) return i + 1;
    }
  }
  return text.length;
}

/// 網址，含 JSON 跳脫的 `https:\/\/`。結尾的標點（句點、逗號、右括號）
/// 不算網址的一部分，反斜線也不算：JSON 字串裡再包的 JSON（例如 fixture 的
/// 回應內文）中，網址後面緊接跳脫引號的 `\`。
final _url = RegExp(
  '''https?:$urlSlash{2}[^\\s"'<>]*[^\\s"'<>.,;:!?)\\]}\\\\]''',
  caseSensitive: false,
);

/// 網址的帳密（`//帳號:密碼@主機`）。
final _userInfo = RegExp(
  '^(https?:$urlSlash{2})[^/\\\\?#@]+@',
  caseSensitive: false,
);

/// query 的分隔：`&`、HTML 的 `&amp;`、JSON 跳脫的 `\u0026`。
final _querySeparator = RegExp(r'&amp;|&|\\{1,31}u0026', caseSensitive: false);

/// 參數的等號，含 JSON 跳脫的 `\u003d`。
final _equals = RegExp(r'=|\\{1,31}u003d', caseSensitive: false);

/// 任一參數名稱以這些字結尾，就是帶簽名的網址。
const _signatureNameEndings = ['sig', 'sign', 'signature', 'hmac'];

/// 帶簽名的網址裡照原樣留下的有效期參數（名稱完全相同，不分大小寫）：值
/// 只是時間，不是憑證（擁有者 2026-11-12）。插件要從遮過的 fixture 讀得到
/// 有效期，契約測試才驗得到。
const _expiryNames = {'deadline', 'expire', 'expires', 'expiry'};

/// 純時間戳：unix 秒（10 位數）或毫秒（13 位數）。其他形式的值照樣遮。
final _timestamp = RegExp(r'^\d{10}(?:\d{3})?$');

bool _isExpiry(String name, String value) =>
    _expiryNames.contains(name.toLowerCase()) && _timestamp.hasMatch(value);

/// 遮掉網址的帳密；帶簽名的網址再把 query 的值全部遮掉、只留參數名稱：同一個網址裡的使用者
/// id、由 IP 算出的值各音源叫法不同，宿主不列音源專屬的名單，所以整段遮。
/// 例外是純時間戳的有效期參數（[_isExpiry]）。沒有簽名參數的網址原樣留著。
String _redactSignedUrl(String rawUrl) {
  final url = rawUrl.replaceFirstMapped(_userInfo, (m) => '${m[1]}$mask@');
  final queryStart = url.indexOf('?');
  if (queryStart < 0) return url;
  final hash = url.indexOf('#', queryStart);
  final queryEnd = hash < 0 ? url.length : hash;
  final query = url.substring(queryStart + 1, queryEnd);

  final parts = <String>[];
  final separators = <String>[];
  var last = 0;
  for (final m in _querySeparator.allMatches(query)) {
    parts.add(query.substring(last, m.start));
    separators.add(m[0]!);
    last = m.end;
  }
  parts.add(query.substring(last));

  final signed = parts.any((part) {
    final name = decodeName(part.split(_equals).first).toLowerCase();
    return _signatureNameEndings.any(name.endsWith);
  });
  if (!signed) return url;

  final out = StringBuffer(url.substring(0, queryStart + 1));
  for (final (i, part) in parts.indexed) {
    final eq = _equals.firstMatch(part);
    if (eq == null ||
        _isExpiry(part.substring(0, eq.start), part.substring(eq.end))) {
      out.write(part);
    } else {
      out.write('${part.substring(0, eq.end)}$mask');
    }
    if (i < separators.length) out.write(separators[i]);
  }
  return (out..write(url.substring(queryEnd))).toString();
}
