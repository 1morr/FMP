import 'package:fmp/core/host_patterns.dart';
import 'package:fmp/core/redaction/redact.dart'
    show decodeName, mask, redactAssignments, redactJsonMembers, urlSlash;

/// 一個插件宣告的、[mask] 之外還要遮的部分（manifest 的 `redact`）。只會比通用的
/// 遮蔽多遮，不能少遮；`redact()` 先做通用的，再套這些。名稱不分大小寫，換個寫法
/// 的也算（[decodeName]）。
class RedactionRules {
  RedactionRules({
    this.mediaHosts = HostPatterns.none,
    Iterable<String> mediaParams = const [],
    this.mediaPath = false,
    Iterable<String> fields = const [],
  }) : _params = {for (final name in mediaParams) name.toLowerCase()},
       _fields = {for (final name in fields) name.toLowerCase()},
       _header = fields.isEmpty
           ? null
           : RegExp(
               '(?<![\\w-])((?:${fields.map(RegExp.escape).join('|')})[ \\t]*:[ \\t]*)'
               '[^\\r\\n,)}\\]]+',
               caseSensitive: false,
             );

  static final none = RedactionRules();

  /// [mediaPath] 與 `mediaParams` 只套在這些主機的網址。
  final HostPatterns mediaHosts;

  /// 簽名寫在路徑裡：除了最後一段（檔名）都遮。
  final bool mediaPath;

  final Set<String> _params;

  /// 任何地方都要遮：JSON 的鍵、`名稱=值`；header 是 [_header]。
  final Set<String> _fields;
  final RegExp? _header;

  /// 對遮過的文字再套一次結果不變。
  String apply(String text) {
    var out = text;
    if (_header case final header?) {
      bool declared(String name) =>
          _fields.contains(decodeName(name).toLowerCase());
      out = redactAssignments(
        redactJsonMembers(
          out,
          declared,
        ).replaceAllMapped(header, (m) => '${m[1]}$mask'),
        declared,
      );
    }
    if (mediaHosts.patterns.isEmpty || (_params.isEmpty && !mediaPath)) {
      return out;
    }
    return out.replaceAllMapped(_url, (m) {
      if (!mediaHosts.matches(decodeName(m[2]!))) return m[0]!;
      return '${m[1]}${_maskPath(m[3]!)}${_maskQuery(m[4]!)}';
    });
  }

  String _maskPath(String path) {
    var previous = '';
    return path.replaceAllMapped(_segment, (m) {
      // 有的網址把參數寫在路徑裡：`/ip/192.0.2.1/id/abc/`。
      final named = _params.contains(previous);
      final signed = mediaPath && m.end < path.length;
      previous = decodeName(m[2]!).toLowerCase();
      return named || signed ? '${m[1]}$mask' : m[0]!;
    });
  }

  String _maskQuery(String rest) => rest.replaceAllMapped(
    _pair,
    (m) => _params.contains(decodeName(m[2]!).toLowerCase())
        ? '${m[1]}${m[2]}${m[3]}$mask'
        : m[0]!,
  );
}

/// 網址：協定、帳密、主機與埠（1，主機是 2），路徑（3），query 與 fragment（4）。
final _url = RegExp(
  '''(https?:$urlSlash{2}(?:[^\\s"'<>/\\\\?#@]*@)?([^\\s"'<>/\\\\?#:@]+)(?::\\d+)?)'''
  '''((?:$urlSlash(?:[^\\s"'<>/\\\\?#]|$_escaped)*)*)([^\\s"'<>]*)''',
  caseSensitive: false,
);

/// JSON 跳脫的一個字，但不是斜線、`&`、`=`、`?`、`#`。
const _escaped = r'\\{1,31}u(?!002[f63]|003[df])[0-9a-f]{4}';

/// 路徑的一段（2）與它前面的斜線（1）。
final _segment = RegExp(
  '($urlSlash)((?:[^/\\\\]|$_escaped)+)',
  caseSensitive: false,
);

/// query 的一組：分隔（1）、名稱（2）、等號（3）與值；分隔可以是 `&amp;` 與 JSON
/// 跳脫的 `\u0026`。值結尾的反斜線不算，那是外層 JSON 的。
final _pair = RegExp(
  '(^\\?|^\\\\{1,31}u003f|&amp;|&|\\\\{1,31}u0026|#)((?:[^=&\\\\#]|$_escaped)+)(=|\\\\{1,31}u003d)'
  r'((?:[^&#\\]|\\+(?!u0026|\\|$).)*)',
  caseSensitive: false,
);
