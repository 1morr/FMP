import 'dart:convert';

import 'package:fmp/core/host_patterns.dart';
import 'package:fmp/core/redaction/redaction_rules.dart';
import 'package:path_parsing/path_parsing.dart';

/// 插件能力（`GLOSSARY.md`）：插件在 manifest 宣告做得到的事。新增能力時在
/// 這裡加一個值，值的名稱就是 manifest 裡的字串，也是插件匯出的函式名；
/// 宿主不認得的字串略過，舊版宿主讀得了新版插件的 manifest。
enum PluginCapability {
  search,
  resolveStream,
  listParts,
  trackInfo,
  charts,
  recommendedPlaylists,
  readPlaylist,
}

/// 搜尋的排序（ADR 0039）：值的名稱就是 manifest 與插件參數裡的字串，名字照
/// YouTube Data API search.list 的 `order`。宿主不認得的字串略過。
enum SearchSort {
  /// 綜合排序。
  relevance,

  /// 最多播放。
  viewCount,

  /// 最新發布。
  date,
}

/// 插件的 manifest（`app/plugins/<id>/manifest.json`）。
///
/// 格式參考 Spotube 的 `plugin.json`（能力與權限分開宣告，ADR 0038）與
/// Chrome 擴充的 `host_permissions`（網域可用 `*.` 開頭涵蓋子網域）：
///
/// ```json
/// {
///   "id": "example",
///   "name": "Example",
///   "version": "1.0.0",
///   "capabilities": ["search"],
///   "searchSorts": ["relevance", "viewCount", "date"],
///   "charts": [
///     {
///       "id": "music",
///       "title": {"en": "Music chart", "zh-TW": "音樂區排行榜"},
///       "description": {"en": "Updated daily", "zh-TW": "每天更新"},
///       "service": "Example Music"
///     }
///   ],
///   "needsLogin": ["recommendedPlaylists"],
///   "domains": ["api.example.com", "*.example.com"],
///   "mediaDomains": ["*.cdn.example.com"],
///   "redact": {
///     "mediaParams": ["sig", "ip"],
///     "mediaPath": true,
///     "fields": ["visitorData"]
///   },
///   "mark": {
///     "short": "Ex",
///     "color": "#FB7299",
///     "paths": [{"pathData": "M1 1h14v14H1z", "fillColor": "#FB7299"}]
///   }
/// }
/// ```
///
/// `mark` 是選填的音源標識（[SourceMark]，ADR 0039）。`searchSorts` 也是選填：
/// 插件支援的搜尋排序，第一個是它的預設，沒宣告就不能排序。`charts` 是
/// 這個插件的每一張榜（[ChartDeclaration]），宣告 `charts` 能力時必填。`needsLogin`
/// 是選填：這些能力登入了這個音源才用（[offers]）。
///
/// `mediaDomains` 是播放網址（含備用與轉址）可以在哪些主機，寫法同 `domains`，
/// 宣告 `resolveStream` 時必填。`redact` 是選填，宣告通用的遮蔽認不得、但不能進
/// log 與 fixture 的部分：媒體網址裡的參數（`mediaParams`，`名稱=值` 與路徑的
/// `/名稱/值/`）、簽名在路徑裡（`mediaPath`，只留檔名），與任何地方的 JSON 鍵、
/// header、參數（`fields`）。
class PluginManifest {
  PluginManifest._({
    required this.id,
    required this.name,
    required this.version,
    required this.capabilities,
    required this.needsLogin,
    required this._hosts,
    required this.mediaDomains,
    required this.redaction,
    required this.mark,
    required this.searchSorts,
    required this.charts,
  });

  /// 解析 manifest；缺欄位、型別不對或格式不合時丟 [FormatException]。
  factory PluginManifest.parse(String source) {
    final json = jsonDecode(source);
    if (json is! Map<String, dynamic>) {
      throw const FormatException('manifest must be a JSON object');
    }
    T field<T>(String name) {
      final value = json[name];
      if (value is! T) throw FormatException('manifest "$name" is missing');
      return value;
    }

    List<String> strings(String name) {
      final list = field<List<dynamic>>(name);
      if (list.any((e) => e is! String)) {
        throw FormatException('manifest "$name" must list strings');
      }
      return list.cast<String>();
    }

    final id = field<String>('id');
    if (!_id.hasMatch(id)) throw FormatException('bad plugin id "$id"');
    final domains = HostPatterns.parse(strings('domains'));
    final declared = strings('capabilities').toSet();
    final mediaDomains =
        declared.contains(PluginCapability.resolveStream.name) ||
            json.containsKey('mediaDomains')
        ? HostPatterns.parse(strings('mediaDomains'))
        : HostPatterns.none;
    // 依宣告的順序、去重、略過不認得的字串。
    final searchSorts = <SearchSort>{
      if (json.containsKey('searchSorts'))
        for (final name in strings('searchSorts'))
          for (final sort in SearchSort.values)
            if (sort.name == name) sort,
    };
    final capabilities = {
      for (final c in PluginCapability.values)
        if (declared.contains(c.name)) c,
    };
    final needsLogin = json.containsKey('needsLogin')
        ? strings('needsLogin')
        : const <String>[];
    return PluginManifest._(
      id: id,
      name: field<String>('name'),
      version: field<String>('version'),
      capabilities: capabilities,
      charts: capabilities.contains(PluginCapability.charts)
          ? _parseCharts(json['charts'])
          : const [],
      needsLogin: {
        for (final c in capabilities)
          if (needsLogin.contains(c.name)) c,
      },
      hosts: domains,
      mediaDomains: mediaDomains,
      redaction: _parseRedaction(json['redact'], mediaDomains),
      searchSorts: List.unmodifiable(searchSorts),
      mark: switch (json['mark']) {
        null => null,
        final Map<String, dynamic> mark => SourceMark._parse(mark),
        _ => throw const FormatException('manifest "mark" must be an object'),
      },
    );
  }

  /// 小寫英數、`_`、`-`；也是曲目的 `TrackRef.pluginId`。
  final String id;
  final String name;
  final String version;
  final Set<PluginCapability> capabilities;

  /// [capabilities] 裡，登入了這個音源才用的；沒登入時音源給的東西沒有用處（例如
  /// 推薦的歌單裡沒有一首播得了）。沒宣告是空的。
  final Set<PluginCapability> needsLogin;

  /// 宣告了 [capability]，而且現在用得上；[signedIn] 是有沒有這個音源的登入身分。
  bool offers(PluginCapability capability, {required bool signedIn}) =>
      capabilities.contains(capability) &&
      (signedIn || !needsLogin.contains(capability));

  /// 插件可以連的主機。`*.example.com` 涵蓋 `example.com` 的子網域，不含
  /// `example.com` 本身。
  List<String> get domains => _hosts.patterns;
  final HostPatterns _hosts;

  /// 拿來看這個音源連不連得上的主機；沒宣告任何主機時是 null。
  String? get apiHost =>
      domains.where((d) => !d.startsWith('*.')).firstOrNull ??
      domains.firstOrNull?.substring(2);

  /// 播放網址可以在哪些主機；沒宣告 `resolveStream` 時是空的。
  final HostPatterns mediaDomains;

  /// 寫 log 與 fixture 前，通用的之外還要遮的部分。
  final RedactionRules redaction;

  /// 插件支援的搜尋排序，第一個是它的預設；沒宣告是空的，就不能排序。
  final List<SearchSort> searchSorts;

  /// 音源標識；插件沒宣告時是 null，畫面就不畫。
  final SourceMark? mark;

  /// 每一張榜，照宣告的順序，第一張是主要的；沒宣告 `charts` 時是空的。
  final List<ChartDeclaration> charts;

  /// [host] 是否在 [domains] 裡（不分大小寫）。
  bool allowsHost(String host) => _hosts.matches(host);
}

RedactionRules _parseRedaction(Object? json, HostPatterns mediaDomains) {
  if (json == null) return RedactionRules.none;
  if (json is! Map<String, dynamic>) {
    throw const FormatException('manifest "redact" must be an object');
  }
  List<String> names(String key) => switch (json[key]) {
    null => const [],
    final List<dynamic> list
        when list.every((e) => e is String && e.trim().isNotEmpty) =>
      list.cast<String>(),
    _ => throw FormatException('manifest "redact.$key" must list names'),
  };
  return RedactionRules(
    mediaHosts: mediaDomains,
    mediaParams: names('mediaParams'),
    mediaPath: switch (json['mediaPath']) {
      null => false,
      final bool value => value,
      _ => throw const FormatException(
        'manifest "redact.mediaPath" must be a boolean',
      ),
    },
    fields: names('fields'),
  );
}

final _id = RegExp(r'^[a-z0-9_-]+$');

/// 插件宣告的一張榜。
class ChartDeclaration {
  const ChartDeclaration({
    required this.id,
    required this._titles,
    this._descriptions = const {},
    this.service,
  });

  /// 在這個插件裡認這張榜，也是插件能力 `charts` 收到的 `chartId`。存進資料庫，
  /// 發佈後不改。
  final String id;

  /// 這張榜來自音源的哪個服務，例如「YouTube Music」；那個服務在這個地區不提供時寫給
  /// 使用者看。沒宣告是 null，就用插件的 `name`。
  final String? service;

  /// 語言標籤（BCP 47，例如 `zh-TW`）對榜名，一定有 `en`。
  final Map<String, String> _titles;

  /// 同 [_titles]，沒宣告是空的。
  final Map<String, String> _descriptions;

  /// 榜名，照 [languageTag] 挑，沒有這個語言就用 `en`（照 Chrome 擴充的
  /// `default_locale` 退回，ADR 0039）。
  String title(String languageTag) => _titles[languageTag] ?? _titles['en']!;

  /// 這張榜是什麼、多久更新、幾首，一句話，語言照 [title] 挑；沒宣告是 null。
  String? description(String languageTag) =>
      _descriptions[languageTag] ?? _descriptions['en'];
}

/// `charts`：至少一張，id 不重複。
List<ChartDeclaration> _parseCharts(Object? json) {
  if (json is! List<dynamic> || json.isEmpty) {
    throw const FormatException('manifest "charts" must list a chart');
  }
  final charts = [
    for (final chart in json)
      if (chart case {'id': final String id, 'title': final Object title}
          when _id.hasMatch(id))
        ChartDeclaration(
          id: id,
          titles: _parseTexts(title, 'title'),
          descriptions: switch (chart['description']) {
            null => const {},
            final Object description => _parseTexts(description, 'description'),
          },
          service: switch (chart['service']) {
            null => null,
            final String service when service.trim().isNotEmpty => service,
            _ => throw const FormatException('a chart "service" must be text'),
          },
        )
      else
        throw const FormatException('a manifest chart needs "id" and "title"'),
  ];
  if ({for (final chart in charts) chart.id}.length != charts.length) {
    throw const FormatException('manifest "charts" has duplicate ids');
  }
  return List.unmodifiable(charts);
}

/// 榜名或說明（[name]）：語言標籤對不是空的字，要有 `en`。
Map<String, String> _parseTexts(Object json, String name) {
  if (json is! Map<String, dynamic>) {
    throw FormatException('a chart "$name" must be an object');
  }
  final texts = <String, String>{};
  for (final MapEntry(:key, :value) in json.entries) {
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('chart "$name" for "$key" must be text');
    }
    texts[key] = value;
  }
  if (!texts.containsKey('en')) {
    throw FormatException('a chart "$name" needs "en"');
  }
  return Map.unmodifiable(texts);
}

/// 音源標識（`docs/design/DESIGN.md`〈音源標識〉）：插件在 manifest 宣告，宿主只負責
/// 畫，Dart 端沒有音源分支。符號是 16×16 畫布上的一串路徑，欄位名照 Android
/// VectorDrawable（`pathData`、`fillColor`、`strokeColor`、`strokeWidth`），
/// 線頭與轉角一律圓角；顏色是 `#RRGGBB`，存成不透明的 ARGB 整數。
class SourceMark {
  SourceMark._({required this.short, required this.color, required this.paths});

  factory SourceMark._parse(Map<String, dynamic> json) {
    final short = json['short'];
    if (short is! String || short.isEmpty) {
      throw const FormatException('mark "short" is missing');
    }
    final paths = json['paths'];
    if (paths is! List || paths.isEmpty) {
      throw const FormatException('mark "paths" must list at least one path');
    }
    return SourceMark._(
      short: short,
      color: _color(json['color'], 'color')!,
      paths: List.unmodifiable([
        for (final path in paths)
          if (path is Map<String, dynamic>)
            MarkPath._parse(path)
          else
            throw const FormatException('mark path must be an object'),
      ]),
    );
  }

  /// 簡稱，例如「B站」；全名是 manifest 的 `name`。
  final String short;

  /// 音源色（ARGB）。
  final int color;

  /// 由下往上畫。
  final List<MarkPath> paths;
}

/// [SourceMark] 的一條路徑：填色、描邊，或兩者都有。
class MarkPath {
  MarkPath._({
    required this.pathData,
    required this.fillColor,
    required this.strokeColor,
    required this.strokeWidth,
  });

  factory MarkPath._parse(Map<String, dynamic> json) {
    final pathData = json['pathData'];
    if (pathData is! String) {
      throw const FormatException('mark path "pathData" is missing');
    }
    try {
      writeSvgPathDataToPath(pathData, _NoPath());
    } on StateError catch (e) {
      throw FormatException('bad mark "pathData": ${e.message}');
    }
    final fill = _color(json['fillColor'], 'fillColor', optional: true);
    final stroke = _color(json['strokeColor'], 'strokeColor', optional: true);
    if (fill == null && stroke == null) {
      throw const FormatException('mark path needs a fill or a stroke');
    }
    final width = json['strokeWidth'];
    if (stroke != null && (width is! num || width <= 0)) {
      throw const FormatException('mark stroke needs a positive "strokeWidth"');
    }
    return MarkPath._(
      pathData: pathData,
      fillColor: fill,
      strokeColor: stroke,
      strokeWidth: stroke == null ? 0 : (width as num).toDouble(),
    );
  }

  /// SVG 路徑字串，座標在 16×16 的畫布上。
  final String pathData;

  /// 填色（ARGB）；不填是 null。
  final int? fillColor;

  /// 描邊色（ARGB）；不描邊是 null。
  final int? strokeColor;

  /// 描邊寬度；不描邊是 0。
  final double strokeWidth;
}

int? _color(Object? value, String name, {bool optional = false}) {
  if (value == null && optional) return null;
  if (value is! String || !_hexColor.hasMatch(value)) {
    throw FormatException('mark "$name" must be #RRGGBB');
  }
  return 0xFF000000 | int.parse(value.substring(1), radix: 16);
}

final _hexColor = RegExp(r'^#[0-9a-fA-F]{6}$');

/// 只用來檢查路徑字串解析得了。
class _NoPath extends PathProxy {
  @override
  void moveTo(double x, double y) {}

  @override
  void lineTo(double x, double y) {}

  @override
  void cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) {}

  @override
  void close() {}
}
