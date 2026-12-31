import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/core/redaction/redact.dart';
import 'package:fmp/core/redaction/redaction_rules.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';

import 'no_network.dart';

/// 插件契約測試的 fixture（architecture〈測試策略〉）：一個插件能力的一個案例，
/// `plugins/<插件 id>/fixtures/<插件能力>/<案例>.json`。
///
/// 格式照 VCR 的 cassette（一串請求與回應），加上呼叫插件能力的參數：
///
/// ```json
/// {
///   "input": {"query": "lemon", "sort": "viewCount", "page": 1},
///   "expect": {},
///   "recorded": "2026-11-12",
///   "interactions": [
///     {
///       "request": {"method": "GET", "url": "https://…"},
///       "response": {"status": 200, "headers": {"content-type": "…"}, "body": "…"}
///     }
///   ]
/// }
/// ```
class PluginFixture {
  PluginFixture({
    required this.input,
    required this.interactions,
    this.expect = const {},
    this.recorded,
  });

  /// 解析 fixture；只有 `input` 的檔是還沒錄的新案例。格式不對時丟
  /// [FormatException]。
  factory PluginFixture.parse(String source) {
    final json = jsonDecode(source);
    if (json is! Map<String, dynamic> || json['input'] is! Map) {
      throw const FormatException('a fixture needs an "input" object');
    }
    final interactions = json['interactions'] ?? const <Object>[];
    if (interactions is! List) {
      throw const FormatException('"interactions" must be a list');
    }
    final expect = json['expect'] ?? const <String, Object?>{};
    if (expect is! Map) {
      throw const FormatException('"expect" must be an object');
    }
    return PluginFixture(
      input: Map<String, Object?>.from(json['input'] as Map),
      expect: Map<String, Object?>.from(expect),
      recorded: json['recorded'] as String?,
      interactions: [
        for (final i in interactions) Interaction._fromJson(i as Map),
      ],
    );
  }

  /// 插件能力的參數，和宿主傳給插件的一樣（例如 search 的 `query`，選填的
  /// `sort` 是 manifest 的 `searchSorts` 宣告過的名字、`page` 是正整數）。
  final Map<String, Object?> input;

  /// 這個案例另外要求的結果，鍵是各插件能力認得的期望（[checkContract]），
  /// 例如 resolveStream 的 `{"expiresAt": true}`：串流要有有效期，
  /// `{"segmentBase": true}`：串流要給 init 與 sidx 的位置，
  /// `{"backupUrls": true}`：至少一個備用網址；search 的
  /// `{"covers": true}`：每首曲目都有封面，`{"largeCovers": true}`：每首都有大封面，`{"playCounts": true}`：每首都有
  /// 播放數，`{"playCountsDescending": true}`：播放數由大到小（排序最多播放），`{"urls": true}`：每首都有網址，`{"more": true}`：結果的
  /// `isEnd` 是 false（還有下一頁），`{"partCounts": true}`：每首都有分 P 數。錄製、
  /// 重播與 live 冒煙測試都套用；錄製時照原樣寫回。
  final Map<String, Object?> expect;

  /// 錄製的日期（`YYYY-MM-DD`）。
  final String? recorded;

  final List<Interaction> interactions;

  /// 回應內文只留 [keep] 列的欄位（[keepFields]）的副本。內文不是 JSON 時
  /// 丟 [FormatException]：裁不了，就不該寫檔。
  PluginFixture trimmed(List<String> keep) => PluginFixture(
    input: input,
    expect: expect,
    recorded: recorded,
    interactions: [
      for (final i in interactions)
        Interaction(
          method: i.method,
          url: i.url,
          status: i.status,
          headers: i.headers,
          body: jsonEncode(keepFields(jsonDecode(i.body), keep)),
        ),
    ],
  );

  /// 寫檔用的文字：兩格縮排、結尾換行。
  String encode() =>
      '${const JsonEncoder.withIndent('  ').convert({
        'input': input,
        if (expect.isNotEmpty) 'expect': expect,
        'recorded': ?recorded,
        'interactions': [for (final i in interactions) i._toJson()],
      })}\n';
}

/// 一次請求與它的回應。[url] 與 [body] 是遮蔽過的文字。
class Interaction {
  const Interaction({
    required this.method,
    required this.url,
    required this.status,
    required this.headers,
    required this.body,
  });

  factory Interaction._fromJson(Map<dynamic, dynamic> json) {
    try {
      final request = json['request'] as Map;
      final response = json['response'] as Map;
      return Interaction(
        method: request['method'] as String,
        url: request['url'] as String,
        status: response['status'] as int,
        headers: Map<String, String>.from(
          response['headers'] as Map? ?? const {},
        ),
        body: response['body'] as String,
      );
    } on TypeError {
      throw const FormatException('an interaction needs request and response');
    }
  }

  final String method;
  final String url;
  final int status;

  /// 名稱小寫。
  final Map<String, String> headers;
  final String body;

  String get request => '$method $url';

  Map<String, Object?> _toJson() => {
    'request': {'method': method, 'url': url},
    'response': {'status': status, 'headers': headers, 'body': body},
  };
}

/// 用 [fixture] 回應宿主網路的請求，零聯網。請求以方法加遮蔽後的網址比對
/// （fixture 裡的網址錄製時已遮蔽，[redact] 對遮過的文字結果不變），每筆只
/// 用一次。對不上的請求記在 [unmatched]，那次請求失敗。
///
/// 不比對請求的 header 與內容：同一個網址的好幾個 POST 照錄製的順序對上。網址裡
/// 每次都變、又不遮的參數（例如 B 站 WBI 簽名的 `wts`、`w_rid`）會讓重播永遠對不上：
/// 用到這種端點的插件能力要先決定怎麼比對。
class FixtureReplay implements HttpClientAdapter {
  FixtureReplay(this.fixture, {this.rules = const []});

  final PluginFixture fixture;

  /// 插件宣告的遮蔽（manifest 的 `redact`），和錄製時一樣。
  final Iterable<RedactionRules> rules;
  final unmatched = <String>[];
  final _used = <int>{};

  /// 沒被用到的錄製請求。
  List<Interaction> get unused => [
    for (final (i, interaction) in fixture.interactions.indexed)
      if (!_used.contains(i)) interaction,
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = redact(options.uri.toString(), rules);
    for (final (i, interaction) in fixture.interactions.indexed) {
      if (!_used.contains(i) &&
          interaction.method == options.method &&
          interaction.url == url) {
        _used.add(i);
        return ResponseBody.fromString(
          interaction.body,
          interaction.status,
          headers: {
            for (final MapEntry(:key, :value) in interaction.headers.entries)
              key: [value],
          },
        );
      }
    }
    final request = '${options.method} $url';
    unmatched.add(request);
    throw StateError('no fixture for $request');
  }

  @override
  void close({bool force = false}) {}
}

/// 對 [plugin] 呼叫 [capability]，回傳違反契約與 [expect]（案例的期望，
/// [PluginFixture.expect]）的地方。插件或音源失敗時照原樣丟出 `AppError`；
/// [input] 或 [expect] 的形狀不對時丟 [FormatException]。
///
/// 新增插件能力時這個 switch 不完整、編譯不過，提醒要補它的契約。
Future<List<String>> checkContract(
  Plugin plugin,
  PluginCapability capability,
  Map<String, Object?> input, {
  Map<String, Object?> expect = const {},
}) async {
  final known = switch (capability) {
    PluginCapability.search => const {
      'covers',
      'largeCovers',
      'playCounts',
      'playCountsDescending',
      'urls',
      'more',
      'partCounts',
    },
    PluginCapability.resolveStream => const {
      'expiresAt',
      'segmentBase',
      'backupUrls',
    },
    PluginCapability.listParts => const <String>{},
    PluginCapability.trackInfo => const {'stats', 'published', 'description'},
    PluginCapability.charts => const {
      'covers',
      'largeCovers',
      'playCounts',
      'urls',
      'partCounts',
      'access',
    },
    PluginCapability.recommendedPlaylists => const {
      'covers',
      'largeCovers',
      'playCounts',
      'trackCounts',
      'urls',
    },
    PluginCapability.readPlaylist => const {
      'covers',
      'largeCovers',
      'urls',
      'pages',
      'unavailable',
      'access',
    },
  };
  final unknown = [
    for (final key in expect.keys)
      if (!known.contains(key)) '${capability.name} has no expectation "$key"',
  ];
  if (unknown.isNotEmpty) return unknown;
  for (final MapEntry(:key, :value) in expect.entries) {
    if (value != true) {
      throw FormatException('expectation "$key" must be true');
    }
  }
  switch (capability) {
    case PluginCapability.search:
      final query = input['query'];
      if (query is! String) {
        throw const FormatException('search input needs a "query" string');
      }
      final sortName = input['sort'];
      final SearchSort? sort;
      if (sortName == null) {
        sort = null;
      } else {
        sort = SearchSort.values.where((s) => s.name == sortName).firstOrNull;
        if (sort == null || !plugin.manifest.searchSorts.contains(sort)) {
          throw FormatException(
            'search input "sort" must be one of the manifest\'s searchSorts, '
            'got $sortName',
          );
        }
      }
      final page = input['page'] ?? 1;
      if (page is! int || page < 1) {
        throw const FormatException(
          'search input "page" must be a positive integer',
        );
      }
      final results = await plugin.search(query, sort: sort, page: page);
      final tracks = results.tracks;
      return [
        ...searchContractViolations(plugin.manifest.id, tracks),
        ...trackExpectationViolations(tracks, expect),
        if (expect.containsKey('playCountsDescending'))
          for (var i = 1; i < tracks.length; i++)
            if ((tracks[i].playCount ?? 0) > (tracks[i - 1].playCount ?? 0))
              'expected play counts from high to low, track $i has more '
                  'plays than track ${i - 1}',
        if (expect.containsKey('more') && results.isEnd)
          'expected more pages, but the plugin says this is the last',
      ];
    case PluginCapability.resolveStream:
      final trackId = input['trackId'];
      if (trackId is! String) {
        throw const FormatException(
          'resolveStream input needs a "trackId" string',
        );
      }
      final stream = await plugin.resolveStream(
        TrackRef(pluginId: plugin.manifest.id, trackId: trackId),
      );
      return [
        ...resolveStreamContractViolations(stream),
        if (expect.containsKey('expiresAt') && stream.expiresAt == null)
          'expected an expiresAt, got none',
        if (expect.containsKey('segmentBase') && stream.segmentBase == null)
          'expected a segmentBase, got none',
        if (expect.containsKey('backupUrls') && stream.backupUrls.isEmpty)
          'expected backupUrls, got none',
      ];
    case PluginCapability.listParts:
      final trackId = input['trackId'];
      if (trackId is! String) {
        throw const FormatException('listParts input needs a "trackId" string');
      }
      final parts = await plugin.listParts(
        Track(
          ref: TrackRef(pluginId: plugin.manifest.id, trackId: trackId),
          title: '',
          author: '',
        ),
      );
      return listPartsContractViolations(trackId, parts);
    case PluginCapability.trackInfo:
      final trackId = input['trackId'];
      if (trackId is! String) {
        throw const FormatException('trackInfo input needs a "trackId" string');
      }
      final info = await plugin.trackInfo(
        TrackRef(pluginId: plugin.manifest.id, trackId: trackId),
      );
      // 形狀由宿主檢查；每個欄位都選填，所以沒有期望時空的也合格。
      String missing(String field) => 'expected a $field, got none';
      return [
        if (expect.containsKey('published') && info.publishedAt == null)
          missing('publishedAtMs'),
        if (expect.containsKey('stats')) ...[
          if (info.playCount == null) missing('playCount'),
          if (info.likeCount == null) missing('likeCount'),
          if (info.commentCount == null) missing('commentCount'),
        ],
        if (expect.containsKey('description') && info.description == null)
          missing('description'),
      ];
    case PluginCapability.charts:
      final limit = input['limit'];
      if (limit is! int || limit < 1) {
        throw const FormatException(
          'charts input needs a positive integer "limit"',
        );
      }
      final chartId = input['chartId'];
      if (chartId is! String) {
        throw const FormatException('charts input needs a "chartId" string');
      }
      final tracks = await plugin.charts(chartId, limit: limit);
      return [
        ...searchContractViolations(
          plugin.manifest.id,
          tracks,
          capability: 'charts',
        ),
        ...trackExpectationViolations(tracks, expect),
      ];
    case PluginCapability.recommendedPlaylists:
      final limit = input['limit'];
      if (limit is! int || limit < 1) {
        throw const FormatException(
          'recommendedPlaylists input needs a positive integer "limit"',
        );
      }
      final playlists = await plugin.recommendedPlaylists(limit: limit);
      List<String> every(String key, bool Function(RemotePlaylist) has) => [
        if (expect.containsKey(key))
          for (final (i, p) in playlists.indexed)
            if (!has(p))
              'expected $key on every playlist, playlist $i has none',
      ];
      return [
        if (playlists.isEmpty) 'recommendedPlaylists returned no playlists',
        ...every('covers', (p) => p.coverUrl != null),
        ...every('largeCovers', (p) => p.coverLargeUrl != null),
        ...every('playCounts', (p) => p.playCount != null),
        ...every('trackCounts', (p) => p.trackCount != null),
        ...every('urls', (p) => p.url != null),
      ];
    case PluginCapability.readPlaylist:
      final playlistId = input['playlistId'];
      if (playlistId is! String) {
        throw const FormatException(
          'readPlaylist input needs a "playlistId" string',
        );
      }
      return _readPlaylistViolations(
        plugin,
        RemotePlaylistRef(pluginId: plugin.manifest.id, playlistId: playlistId),
        expect,
      );
  }
}

/// 插件能力 readPlaylist 的契約：照權杖讀到最後一頁，讀到的加上聽不到的要等於
/// 標示的首數，少給不能不說。
Future<List<String>> _readPlaylistViolations(
  Plugin plugin,
  RemotePlaylistRef ref,
  Map<String, Object?> expect,
) async {
  final tracks = <Track>[];
  var unavailable = 0;
  var pages = 0;
  int? stated;
  String? token;
  do {
    final page = await plugin.readPlaylist(ref, pageToken: token);
    if (pages++ == 0) stated = page.playlist!.trackCount;
    tracks.addAll(page.tracks);
    unavailable += page.unavailableCount;
    if (page.nextPageToken != null && page.nextPageToken == token) {
      return ['page $pages gives its own token again'];
    }
    token = page.nextPageToken;
  } while (token != null);
  return [
    ...searchContractViolations(
      plugin.manifest.id,
      tracks,
      capability: 'readPlaylist',
    ),
    ...trackExpectationViolations(tracks, expect),
    if (stated == null)
      'the playlist does not state its track count'
    else if (tracks.length + unavailable != stated)
      'the playlist states $stated tracks, but gave ${tracks.length} and '
          '$unavailable unavailable',
    if (expect.containsKey('pages') && pages < 2)
      'expected more than one page, got $pages',
    if (expect.containsKey('unavailable') && unavailable == 0)
      'expected unavailable tracks, got none',
  ];
}

/// search 與 charts 共用的曲目期望：每首都有封面、大封面、播放數、網址、分 P 數。
List<String> trackExpectationViolations(
  List<Track> tracks,
  Map<String, Object?> expect,
) {
  List<String> every(String key, String what, bool Function(Track) has) => [
    if (expect.containsKey(key))
      for (final (i, t) in tracks.indexed)
        if (!has(t)) 'expected $what on every track, track $i has none',
  ];
  return [
    ...every('covers', 'a cover', (t) => t.coverUrl != null),
    ...every('largeCovers', 'a large cover', (t) => t.coverLargeUrl != null),
    ...every('playCounts', 'a play count', (t) => t.playCount != null),
    ...every('urls', 'a url', (t) => t.url != null),
    ...every('partCounts', 'a part count', (t) => t.partCount != null),
    if (expect.containsKey('access') && tracks.every((t) => t.access == null))
      'expected a track that cannot be heard now, got none',
  ];
}

/// 插件能力 listParts 的契約（`app/plugins/host.d.ts`）：分 P 不是空的、含傳入
/// 的那首、id 不重複（宿主已檢查）、每個都有標題。
List<String> listPartsContractViolations(String trackId, List<Track> parts) => [
  if (parts.isEmpty) 'listParts returned no parts',
  if (parts.isNotEmpty && !parts.any((p) => p.ref.trackId == trackId))
    'listParts did not include the track it was asked about ($trackId)',
  if (parts.map((p) => p.ref).toSet().length != parts.length)
    'listParts returned duplicate ids',
  for (final (i, p) in parts.indexed)
    if (p.title.trim().isEmpty) 'part $i: empty title',
];

/// 插件能力 search（與 charts）的契約（`app/plugins/host.d.ts`）：錄製的案例
/// 有結果，每首曲目屬於這個插件、有 id 與標題，時長不知道就不給，給了就是正
/// 的；播放數給了就不是負的。
List<String> searchContractViolations(
  String pluginId,
  List<Track> tracks, {
  String capability = 'search',
}) => [
  if (tracks.isEmpty) '$capability returned no tracks',
  for (final (i, t) in tracks.indexed) ...[
    if (t.ref.pluginId != pluginId)
      'track $i: plugin id is "${t.ref.pluginId}"',
    if (t.ref.trackId.isEmpty) 'track $i: empty track id',
    if (t.title.trim().isEmpty) 'track $i: empty title',
    if (t.duration case final d? when d <= Duration.zero)
      'track $i: duration $d is not positive',
    if (t.playCount case final n? when n < 0)
      'track $i: play count $n is negative',
  ],
];

/// 插件能力 resolveStream 的契約（`app/plugins/host.d.ts`）：網址是 http(s)
/// 的絕對網址（宿主已檢查），其餘欄位不知道就不給，給了就要有意義。
/// 有效期只檢查晚於 epoch：重播的是過去錄的回應，早就過期了。
List<String> resolveStreamContractViolations(AudioStream stream) => [
  if (stream.headers.keys.any((name) => name.trim().isEmpty))
    'empty header name',
  if (stream.expiresAt case final at? when at.millisecondsSinceEpoch <= 0)
    'expiresAt $at is not after the epoch',
  if (stream.codec case final codec? when codec.trim().isEmpty) 'empty codec',
  if (stream.bitrate case final bitrate? when bitrate <= 0)
    'bitrate $bitrate is not positive',
];

/// 對 [bundle] 的插件跑 [capability] 的契約，網路經 [httpAdapter]。回傳
/// 插件丟的錯誤與違反契約的地方；空的就是通過。
Future<List<String>> runContract(
  PluginBundle bundle,
  PluginCapability capability,
  Map<String, Object?> input, {
  required Log log,
  required HttpClientAdapter httpAdapter,
  Map<String, Object?> expect = const {},
}) async {
  final host = PluginHost(
    bundles: [bundle],
    log: log,
    httpAdapter: httpAdapter,
  );
  try {
    if (host.plugins.isEmpty) return ['the plugin did not load; see the log'];
    return await checkContract(
      host.plugins.single,
      capability,
      input,
      expect: expect,
    );
  } catch (e) {
    return ['${capability.name} threw $e'];
  } finally {
    await host.close();
  }
}

/// 用 [fixture] 重播跑 [runContract]，再加上沒有 fixture 的請求與沒用到的
/// 錄製請求。有請求沒有 fixture 時，插件因此丟的錯不另外列。空的就是通過。
Future<List<String>> runContractCase(
  PluginBundle bundle,
  PluginCapability capability,
  PluginFixture fixture, {
  required Log log,
}) async {
  final replay = FixtureReplay(
    fixture,
    rules: [PluginManifest.parse(bundle.manifest).redaction],
  );
  final problems = await runContract(
    bundle,
    capability,
    fixture.input,
    log: log,
    httpAdapter: replay,
    expect: fixture.expect,
  );
  return [
    for (final request in replay.unmatched) 'no fixture for $request',
    if (replay.unmatched.isEmpty) ...problems,
    for (final i in replay.unused) 'unused fixture request ${i.request}',
  ];
}

/// 錄製：把請求交給 [inner]（錄製時是真的網路），回應照原樣交回插件，
/// 同時把遮蔽過的請求與回應記在 [recorded]。原始的值不留在這裡，寫檔只寫
/// [recorded]。回應的 header 只留宿主讀的 [recordedHeaders]：其他的
/// （`set-cookie`、CDN 的追蹤 header）宿主用不到，也可能帶著 IP。
class RecordingHttp implements HttpClientAdapter {
  RecordingHttp(this.inner, {this.rules = const []});

  static const recordedHeaders = {'content-type', 'location'};

  final HttpClientAdapter inner;

  /// 插件宣告的遮蔽（manifest 的 `redact`）。
  final Iterable<RedactionRules> rules;
  final recorded = <Interaction>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final response = await inner.fetch(options, requestStream, cancelFuture);
    final bytes = await response.stream.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (b, chunk) => b..add(chunk),
    );
    final body = bytes.takeBytes();
    recorded.add(
      Interaction(
        method: options.method,
        url: redact(options.uri.toString(), rules),
        status: response.statusCode,
        headers: {
          for (final MapEntry(:key, :value) in response.headers.entries)
            if (recordedHeaders.contains(key.toLowerCase()))
              key.toLowerCase(): redact(
                key.toLowerCase() == 'location'
                    ? _absolute(options.uri, value.join(', '))
                    : value.join(', '),
                rules,
              ),
        },
        body: redact(utf8.decode(body, allowMalformed: true), rules),
      ),
    );
    return ResponseBody.fromBytes(
      body,
      response.statusCode,
      headers: response.headers,
      statusMessage: response.statusMessage,
      isRedirect: response.isRedirect,
    );
  }

  /// 錄了哪些請求，一行一個（已遮蔽），給手動執行的人看。
  String get summary =>
      recorded.map((i) => '  ${i.request} -> ${i.status}').join('\n');

  @override
  void close({bool force = false}) => inner.close(force: force);
}

/// 轉址去哪，以 [from] 解析成絕對網址：遮蔽要看得到主機。解析不了的整個遮掉。
String _absolute(Uri from, String location) {
  final target = Uri.tryParse(location);
  return target == null ? mask : '${from.resolveUri(target)}';
}

/// 打真實網路的 [RecordingHttp]，照 [manifest] 遮蔽，只給 `live` tag 的測試用。
RecordingHttp liveRecording(PluginManifest manifest) => RecordingHttp(
  IOHttpClientAdapter(createHttpClient: realHttpClient),
  rules: [manifest.redaction],
);

/// 只留 [paths] 列的欄位，key 的順序照原本的（照 MongoDB projection 的
/// 慣例）：路徑以 `.` 分隔，遇到陣列就套到每個元素；路徑指到物件時整個留下；
/// 不存在的路徑略過。
///
/// fixture 的回應內文只留插件會讀的欄位（擁有者 2026-11-12）：音源回應裡的
/// 使用者 id、頭像網址、追蹤用的 id 插件用不到，不進公開 repo。
Object? keepFields(Object? value, List<String> paths) =>
    _keep(value, [for (final p in paths) p.split('.')]);

Object? _keep(Object? value, List<List<String>> paths) {
  if (paths.any((p) => p.isEmpty)) return value;
  return switch (value) {
    List<dynamic> list => [for (final e in list) _keep(e, paths)],
    Map<String, dynamic> map => {
      for (final MapEntry(:key, :value) in map.entries)
        if (paths.any((p) => p.first == key))
          key: _keep(value, [
            for (final p in paths)
              if (p.first == key) p.sublist(1),
          ]),
    },
    _ => value,
  };
}

/// 提交的 fixture 是否裁過：回應內文要是 JSON，而且只有 [keep] 列的欄位。
List<String> untrimmedResponses(PluginFixture fixture, List<String> keep) {
  final problems = <String>[];
  for (final (i, interaction) in fixture.interactions.indexed) {
    final Object? json;
    try {
      json = jsonDecode(interaction.body);
    } on FormatException {
      problems.add(
        'interactions[$i] body is not JSON, so it cannot be trimmed',
      );
      continue;
    }
    if (jsonEncode(keepFields(json, keep)) != jsonEncode(json)) {
      problems.add('interactions[$i] keeps fields outside keep.json');
    }
  }
  return problems;
}

/// fixture 裡沒遮到的 cookie、token、簽名網址：回傳遮蔽函式（[redact]）還會
/// 改動的地方。遮過的 fixture 每個字串都是 [redact] 的不動點；整份文字也查
/// 一次，抓到值不是字串、或敏感名稱是 JSON 鍵的情況（例如
/// `"set-cookie": "…"`）。字串裡的 JSON（回應內文）要解開來查，跳脫的引號
/// 會讓整份文字的檢查看不到它。
List<String> unredactedValues(
  String source, [
  Iterable<RedactionRules> rules = const [],
]) {
  final found = <String>[];
  void walk(Object? value, String path) {
    switch (value) {
      case String s when redact(s, rules) != s:
        found.add(path);
      case Map<String, dynamic> m:
        for (final MapEntry(:key, :value) in m.entries) {
          walk(value, path.isEmpty ? key : '$path.$key');
        }
      case List<dynamic> l:
        for (final (i, e) in l.indexed) {
          walk(e, '$path[$i]');
        }
    }
  }

  final json = jsonDecode(source);
  walk(json, '');
  // 相對的 `location` 看不出是哪台主機，宣告的遮蔽套不到它；錄製工具會先解析。
  if (json case {'interactions': final List<dynamic> interactions}) {
    for (final (i, interaction) in interactions.indexed) {
      if (interaction
          case {'response': {'headers': {'location': final String location}}}
          when location != mask &&
              !(Uri.tryParse(location)?.hasScheme ?? false)) {
        found.add('interactions[$i].response.headers.location');
      }
    }
  }
  final redacted = redact(source, rules);
  if (found.isEmpty && redacted != source) {
    // 遮蔽可能把多行的值換成一行，之後的行號就對不上，所以只報第一處。
    final before = source.split('\n');
    final after = redacted.split('\n');
    var line = 0;
    while (line < before.length &&
        line < after.length &&
        before[line] == after[line]) {
      line++;
    }
    found.add('line ${line + 1}');
  }
  return found;
}

/// `app/plugins/` 底下的一個插件：有 `manifest.json` 的子目錄（和
/// `build.mjs`、`bundled_plugins.dart` 的認法一樣）。
class PluginDirectory {
  PluginDirectory._(this.dir, this.bundle, this.manifest);

  final Directory dir;

  /// manifest 與提交的打包產物 `dist/plugin.js`。
  final PluginBundle bundle;
  final PluginManifest manifest;

  String get id => manifest.id;
}

/// [root]（通常是 `plugins`）底下的插件，依目錄名排序。
List<PluginDirectory> pluginDirectories(Directory root) {
  final dirs = [
    for (final dir in root.listSync().whereType<Directory>())
      if (File('${dir.path}/manifest.json').existsSync()) dir,
  ]..sort((a, b) => a.path.compareTo(b.path));
  return [
    for (final dir in dirs)
      () {
        final manifest = File('${dir.path}/manifest.json').readAsStringSync();
        final code = File('${dir.path}/dist/plugin.js').readAsStringSync();
        return PluginDirectory._(
          dir,
          PluginBundle(manifest: manifest, code: code),
          PluginManifest.parse(manifest),
        );
      }(),
  ];
}

/// 插件宣告的每個插件能力與它的案例（`fixtures/<插件能力>/*.json`，依檔名
/// 排序）。
Map<PluginCapability, List<File>> fixtureFiles(PluginDirectory plugin) => {
  for (final capability in PluginCapability.values)
    if (plugin.manifest.capabilities.contains(capability))
      capability: _jsonFiles(_fixtureDir(plugin, capability.name)),
};

/// 每個插件能力的 fixture 只留哪些回應欄位：`fixtures/keep.json`，例如
/// `{"search": ["code", "data.result.title"]}`（路徑寫法見 [keepFields]）。
/// 音源回應的形狀由插件決定，所以清單放在插件目錄裡，宿主與測試不寫音源
/// 專屬的欄位名（ADR 0038）。
Map<PluginCapability, List<String>> keptFields(PluginDirectory plugin) {
  final file = File('${plugin.dir.path}/fixtures/keep.json');
  if (!file.existsSync()) return {};
  final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  return {
    for (final c in PluginCapability.values)
      if (json[c.name] case final List<dynamic> paths) c: paths.cast<String>(),
  };
}

/// 宣告了插件能力卻沒有案例或沒有 `keep.json` 的欄位清單，或 `fixtures/`
/// 底下有沒宣告的插件能力的目錄（多半是打錯字，那些案例永遠不會跑）。
List<String> fixtureProblems(PluginDirectory plugin) {
  final declared = {for (final c in plugin.manifest.capabilities) c.name};
  final root = Directory('${plugin.dir.path}/fixtures');
  final present = root.existsSync()
      ? [
          for (final dir in root.listSync().whereType<Directory>())
            dir.uri.pathSegments.where((s) => s.isNotEmpty).last,
        ]
      : <String>[];
  final kept = keptFields(plugin);
  return [
    for (final MapEntry(:key, :value) in fixtureFiles(plugin).entries) ...[
      if (value.isEmpty)
        '${plugin.id} declares ${key.name} but has no '
            'fixtures/${key.name}/*.json',
      if (!kept.containsKey(key))
        '${plugin.id} declares ${key.name} but fixtures/keep.json does not '
            'list its fields',
    ],
    for (final name in present..sort())
      if (!declared.contains(name))
        '${plugin.id} has fixtures/$name but does not declare that capability',
  ];
}

Directory _fixtureDir(PluginDirectory plugin, String capability) =>
    Directory('${plugin.dir.path}/fixtures/$capability');

List<File> _jsonFiles(Directory dir) => dir.existsSync()
    ? ([
        for (final f in dir.listSync().whereType<File>())
          if (f.path.endsWith('.json')) f,
      ]..sort((a, b) => a.path.compareTo(b.path)))
    : [];
