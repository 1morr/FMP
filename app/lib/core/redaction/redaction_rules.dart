import 'package:fmp/core/host_patterns.dart';
import 'package:fmp/core/redaction/redact.dart' show mask, redactJsonMembers;

/// 一個插件宣告的、[mask] 之外還要遮的部分（manifest 的 `redact`）。只會比通用的
/// 遮蔽多遮，不能少遮；`redact()` 先做通用的，再套這些。名稱都不分大小寫。
class RedactionRules {
  RedactionRules({
    this.mediaHosts = HostPatterns.none,
    Iterable<String> mediaParams = const [],
    this.mediaPath = false,
    Iterable<String> fields = const [],
  }) : mediaParams = {for (final name in mediaParams) name.toLowerCase()},
       fields = {for (final name in fields) name.toLowerCase()},
       _fields = fields.isEmpty ? null : _FieldPatterns(fields);

  static final none = RedactionRules();

  /// [mediaPath] 與 `mediaParams` 只套在這些主機的網址。
  final HostPatterns mediaHosts;

  /// 簽名寫在路徑裡：除了最後一段（檔名）都遮。
  final bool mediaPath;

  /// 媒體網址裡要遮的參數，小寫。
  final Set<String> mediaParams;

  /// 任何地方都要遮的欄位，小寫。
  final Set<String> fields;

  final _FieldPatterns? _fields;

  /// 對遮過的文字再套一次結果不變。
  String apply(String text) {
    var out = text;
    if (_fields case final fields?) out = fields.apply(out);
    if (mediaHosts.patterns.isEmpty || (mediaParams.isEmpty && !mediaPath)) {
      return out;
    }
    return out.replaceAllMapped(_url, (m) {
      if (!mediaHosts.matches(m[2]!)) return m[0]!;
      return '${m[1]}${_maskPath(m[3]!)}${_maskQuery(m[4]!)}';
    });
  }

  String _maskPath(String path) {
    if (path.isEmpty) return path;
    final slash = path.startsWith(r'\') ? r'\/' : '/';
    final segments = path.split(_slash);
    for (var i = 1; i < segments.length; i++) {
      // 有的網址把參數寫在路徑裡：`/ip/192.0.2.1/id/abc/`。
      final named = mediaParams.contains(segments[i - 1].toLowerCase());
      final signed = mediaPath && i < segments.length - 1;
      if ((named || signed) && segments[i].isNotEmpty) segments[i] = mask;
    }
    return segments.join(slash);
  }

  String _maskQuery(String rest) => rest.replaceAllMapped(
    _pair,
    (m) => mediaParams.contains(m[2]!.toLowerCase())
        ? '${m[1]}${m[2]}=$mask'
        : m[0]!,
  );
}

/// 網址：協定、帳密、主機與埠（1，主機是 2），路徑（3），query 與 fragment（4）。
/// 斜線可以是 JSON 跳脫的 `\/`。
final _url = RegExp(
  r'''(https?:(?:\\?/){2}(?:[^\s"'<>/\\?#@]*@)?([^\s"'<>/\\?#:@]+)(?::\d+)?)'''
  r'''((?:\\?/[^\s"'<>/\\?#]*)*)([^\s"'<>]*)''',
  caseSensitive: false,
);
final _slash = RegExp(r'\\?/');

/// query 的一組 `名稱=值`；分隔可以是 `&amp;` 與 JSON 跳脫的 `\u0026`。
final _pair = RegExp(
  r'(^\?|&amp;|&|\\u0026|#)([^=&\\#]+)=((?:(?!&|\\|#).)*)',
  caseSensitive: false,
);

/// 任何地方都要遮的欄位：JSON 的鍵（包在字串裡、引號被跳脫的也算）、header、
/// `名稱=值`。
class _FieldPatterns {
  _FieldPatterns(Iterable<String> names)
    : _names = {for (final name in names) name.toLowerCase()} {
    final name = '(?:${names.map(RegExp.escape).join('|')})';
    // 反斜線限 255 個（跳脫 8 層）：不限的話，一長串反斜線要好幾秒。
    _escapedJson = RegExp(
      '((\\\\{1,255}")$name\\2\\s*:\\s*)(?:\\2.*?(?:\\2|\$)|[^\\s"\\\\,}\\]]+)',
      caseSensitive: false,
    );
    _header = RegExp(
      '(?<![\\w-])($name[ \\t]*:[ \\t]*)[^\\r\\n,)}\\]]+',
      caseSensitive: false,
    );
    _assigned = RegExp(
      '(?<![\\w.-])($name\\s*=\\s*)[^&;#\\\\\\s"\'<>,)}\\]]+',
      caseSensitive: false,
    );
  }

  final Set<String> _names;
  late final RegExp _escapedJson;
  late final RegExp _header;
  late final RegExp _assigned;

  String apply(String text) =>
      redactJsonMembers(text, (name) => _names.contains(name.toLowerCase()))
          .replaceAllMapped(_escapedJson, (m) => '${m[1]}${m[2]}$mask${m[2]}')
          .replaceAllMapped(_header, (m) => '${m[1]}$mask')
          .replaceAllMapped(_assigned, (m) => '${m[1]}$mask');
}
