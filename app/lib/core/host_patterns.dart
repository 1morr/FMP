/// 主機名稱的清單，寫法照 Chrome 擴充的 `host_permissions`：`a.example.com`
/// 只是那一台，`*.example.com` 是 `example.com` 的子網域，不含它本身。
///
/// 拒收 IP、本機與區網的名稱，和開放給任何人註冊的後綴（`*.com.cn`）或共用的
/// CDN（`*.akamaized.net`）：萬用字元放在那裡等於誰都能進來。
class HostPatterns {
  /// 有一個不合格就丟 [FormatException]。
  factory HostPatterns.parse(Iterable<String> patterns) {
    final lower = [for (final p in patterns) p.toLowerCase()];
    for (final pattern in lower) {
      if (!_pattern.hasMatch(pattern) || _isLocal(pattern)) {
        throw FormatException('bad domain "$pattern"');
      }
      if (pattern.startsWith('*.') && _isShared(pattern.substring(2))) {
        throw FormatException('domain "$pattern" is open to anyone');
      }
    }
    return HostPatterns._(List.unmodifiable(lower));
  }

  const HostPatterns._(this.patterns);

  static const none = HostPatterns._([]);

  /// 小寫，順序照給的。
  final List<String> patterns;

  /// 不分大小寫。
  bool matches(String host) {
    final h = host.toLowerCase();
    return patterns.any(
      (p) => p.startsWith('*.') ? h.endsWith(p.substring(1)) : h == p,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HostPatterns && other.patterns.join(' ') == patterns.join(' ');

  @override
  int get hashCode => patterns.join(' ').hashCode;

  @override
  String toString() => 'HostPatterns(${patterns.join(', ')})';
}

/// 主機名稱，或 `*.` 加主機名稱；萬用字元只能在開頭，不帶連接埠。
final _pattern = RegExp(r'^(\*\.)?[a-z0-9-]+(\.[a-z0-9-]+)+$');

/// IP（最後一段是數字的都算）或只在本機、區網有意義的名稱（RFC 6761、6762、
/// 8375）。
bool _isLocal(String pattern) {
  final last = pattern.split('.').last;
  return RegExp(r'^\d').hasMatch(last) ||
      const {'localhost', 'local', 'internal', 'lan', 'arpa'}.contains(last);
}

/// 不是完整的 Public Suffix List，只擋常見的寫錯：`com.cn`、`co.uk` 這種兩段的
/// 國家後綴，與大家共用的 CDN、儲存空間（它們底下的也算，例如
/// `s3.amazonaws.com`）。
bool _isShared(String base) {
  final labels = base.split('.');
  if (labels.length == 2 &&
      labels.last.length == 2 &&
      const {
        'ac',
        'co',
        'com',
        'edu',
        'go',
        'gov',
        'idv',
        'ne',
        'net',
        'or',
        'org',
      }.contains(labels.first)) {
    return true;
  }
  return const {
    'akamaihd.net',
    'akamaized.net',
    'aliyuncs.com',
    'amazonaws.com',
    'appspot.com',
    'azureedge.net',
    'b-cdn.net',
    'blogspot.com',
    'cloudfront.net',
    'digitaloceanspaces.com',
    'edgekey.net',
    'edgesuite.net',
    'fastly.net',
    'firebaseapp.com',
    'github.io',
    'googleapis.com',
    'herokuapp.com',
    'myqcloud.com',
    'netlify.app',
    'pages.dev',
    'qiniucdn.com',
    'r2.dev',
    'vercel.app',
    'web.app',
    'windows.net',
    'workers.dev',
  }.any((shared) => base == shared || base.endsWith('.$shared'));
}
