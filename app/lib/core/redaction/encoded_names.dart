import 'package:fmp/core/redaction/redact.dart' show isSensitiveName, mask;
import 'package:fmp/core/redaction/redaction_rules.dart';

/// 遮蔽的第二步：[text] 是第一步遮過的，這裡再遮掉名稱換了寫法、第一步認不得的
/// （JSON 的 `visitor\u0044ata`、網址的 `%69d`、`\u003d` 當等號），與 [original]
/// 裡 `Bearer` 後面的值（`token=Bearer 值` 第一步只會遮到 `Bearer`）。
///
/// 只把一段文字換成 [mask]，其他原樣留下，所以不會比第一步少遮。名稱最多往回看
/// [_nameLimit] 個字，時間和長度成正比。
String redactEncodedNames(
  String text, {
  required String original,
  required Iterable<RedactionRules> rules,
}) {
  var out = _maskBearers(text, original);
  if (!_encoded.hasMatch(out)) return out;
  for (final rule in rules) {
    if (rule.mediaHosts.patterns.isEmpty) continue;
    out = out.replaceAllMapped(
      _url,
      (m) => rule.mediaHosts.matches(m[2]!)
          ? '${m[1]}${_maskPath(m[3]!, rule)}${_maskQuery(m[4]!, rule)}'
          : m[0]!,
    );
  }
  return _maskNamed(
    out,
    (name) =>
        isSensitiveName(name) ||
        rules.any((rule) => rule.fields.contains(name.toLowerCase())),
  );
}

const _nameLimit = 128;

/// 有這些才可能是換了寫法的名稱、斜線或等號。
final _encoded = RegExp(
  r'%[0-7][0-9a-f]|\\u00[0-7][0-9a-f]',
  caseSensitive: false,
);

final _encodedChar = RegExp(
  r'\\{1,31}u00([0-7][0-9a-f])|%([0-7][0-9a-f])',
  caseSensitive: false,
);

/// 解開 [raw] 裡的 `\u0044` 與 `%44`，再取最後一段名稱：前面可能黏著解出來的 `&`。
/// 名稱都是 ASCII。
String _decode(String raw) {
  final name = raw.replaceAllMapped(
    _encodedChar,
    (m) => String.fromCharCode(int.parse(m[1] ?? m[2]!, radix: 16)),
  );
  var start = name.length;
  while (start > 0 && _nameChar(name.codeUnitAt(start - 1))) {
    start--;
  }
  return name.substring(start);
}

bool _nameChar(int c) =>
    c >= 0x30 && c <= 0x39 ||
    c >= 0x41 && c <= 0x5a ||
    c >= 0x61 && c <= 0x7a ||
    c == 0x5f ||
    c == 0x2d ||
    c == 0x2e;

String _maskBearers(String text, String original) {
  final values = {for (final m in _bearer.allMatches(original)) m[1]!};
  if (values.isEmpty) return text;
  return text.replaceAllMapped(
    _bearerValue,
    (m) => values.contains(m[0]) ? mask : m[0]!,
  );
}

/// 同第一步的樣式，另外認緊接在 `\u003d` 後面的：那裡沒有字界。
final _bearer = RegExp(
  r'(?:\b|(?<=\\u003d))bearer\s+([\w.~+/=-]{8,})',
  caseSensitive: false,
);
final _bearerValue = RegExp(r'(?<![\w.~+/=-])[\w.~+/=-]{8,}');

/// 名稱後面的分隔：JSON 的鍵收尾的引號加冒號，或等號。
final _separator = RegExp(
  r'(?<!\\)(\\{0,255})"\s{0,8}:\s{0,8}|=|\\{1,31}u003d',
  caseSensitive: false,
);

String _maskNamed(String text, bool Function(String name) sensitive) {
  final out = StringBuffer();
  var copied = 0;
  for (final m in _separator.allMatches(text)) {
    if (m.start < copied) continue;
    final raw = _nameBefore(text, m.start, copied);
    // 平常寫法的名稱是第一步的事。
    if (!raw.contains('%') && !raw.contains(r'\') && m[0] == '=') continue;
    if (m[1] != null && !raw.contains('%') && !raw.contains(r'\')) continue;
    if (!sensitive(_decode(raw))) continue;
    final escape = m[1];
    final end = escape == null
        ? _plainEnd(text, m.end)
        : _jsonEnd(text, m.end, escape.length);
    if (end == m.end) continue;
    out
      ..write(text.substring(copied, m.end))
      ..write(escape == null ? mask : '$escape"$mask$escape"');
    copied = end;
  }
  if (copied == 0) return text;
  return (out..write(text.substring(copied))).toString();
}

/// 結束在 [end] 的名稱，照原來的寫法。
String _nameBefore(String text, int end, int from) {
  final limit = end - _nameLimit > from ? end - _nameLimit : from;
  var start = end;
  while (start > limit) {
    final c = text.codeUnitAt(start - 1);
    if (_nameChar(c) || c == 0x25) {
      start--;
    } else if (c == 0x5c && _unicodeEscape.matchAsPrefix(text, start) != null) {
      start--;
      while (start > limit && text.codeUnitAt(start - 1) == 0x5c) {
        start--;
      }
    } else {
      break;
    }
  }
  return text.substring(start, end);
}

final _unicodeEscape = RegExp('u00[0-7][0-9a-fA-F]');

/// `鍵=值` 的值到哪裡：分隔的 `&`（含 `\u0026`）、`;`、`#`、空白、引號或括號。
int _plainEnd(String text, int start) {
  var i = start;
  while (i < text.length) {
    if (text[i] == r'\') {
      final escape = _valueEscape.matchAsPrefix(text, i);
      if (escape == null) return i;
      i = escape.end;
    } else if ('&;#"\'<>,)]}'.contains(text[i]) || text[i].trim().isEmpty) {
      return i;
    } else {
      i++;
    }
  }
  return i;
}

final _valueEscape = RegExp(r'\\{1,31}(?:/|u(?!0026)[0-9a-fA-F]{4})');

/// JSON 的值到哪裡；這一層的引號前有 [level] 個反斜線（字串裡的第 n 層是 2ⁿ−1 個）。
/// 陣列與物件到對應的右括號，沒有收尾就到外層字串或文字的結尾。
int _jsonEnd(String text, int start, int level) {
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
      // 比這一層少：外層的字串結束了。多的時候，扣掉成對的才是收尾。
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

/// 斜線，含 JSON 跳脫的 `\/`、`\u002F`。
const _slash = r'(?:\\{0,31}/|\\{1,31}u002f)';

/// JSON 跳脫的一個字，但不是斜線、`&`、`=`、`?`、`#`。
const _escaped = r'\\{1,31}u(?!002[f63]|003[df])[0-9a-f]{4}';

/// 網址：協定、帳密、主機與埠（1，主機是 2），路徑（3），query 與 fragment（4）。
final _url = RegExp(
  '''(https?:$_slash{2}(?:[^\\s"'<>/\\\\?#@]*@)?([^\\s"'<>/\\\\?#:@]+)(?::\\d+)?)'''
  '''((?:$_slash(?:[^\\s"'<>/\\\\?#]|$_escaped)*)*)([^\\s"'<>]*)''',
  caseSensitive: false,
);

/// 路徑的一段（2）與它前面的斜線（1）。
final _segment = RegExp(
  '($_slash)((?:[^/\\\\]|$_escaped)+)',
  caseSensitive: false,
);

/// query 的一組：分隔（1）、名稱（2）、等號（3）與值。值結尾的反斜線不算，那是外層
/// JSON 的。
final _pair = RegExp(
  '(^\\?|^\\\\{1,31}u003f|&amp;|&|\\\\{1,31}u0026|#)((?:[^=&\\\\#]|$_escaped)+)(=|\\\\{1,31}u003d)'
  r'((?:[^&#\\]|\\{1,31}(?!u0026|\\|$).)*)',
  caseSensitive: false,
);

/// 太長的不會是宣告過的名稱。
bool _declared(String raw, RedactionRules rule) =>
    raw.length <= _nameLimit &&
    rule.mediaParams.contains(_decode(raw).toLowerCase());

String _maskPath(String path, RedactionRules rule) {
  var previous = '';
  return path.replaceAllMapped(_segment, (m) {
    final named = _declared(previous, rule);
    final signed = rule.mediaPath && m.end < path.length;
    previous = m[2]!;
    return named || signed ? '${m[1]}$mask' : m[0]!;
  });
}

String _maskQuery(String rest, RedactionRules rule) => rest.replaceAllMapped(
  _pair,
  (m) => _declared(m[2]!, rule) ? '${m[1]}${m[2]}${m[3]}$mask' : m[0]!,
);
