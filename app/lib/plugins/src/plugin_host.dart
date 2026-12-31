import 'dart:async';

import 'package:dio/dio.dart' show HttpClientAdapter;
import 'package:fjs/fjs.dart';
import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/domain/track_info.dart';
import 'package:fmp/plugins/src/host_network.dart';
import 'package:fmp/plugins/src/js_engine.dart';
import 'package:fmp/plugins/src/manifest.dart';
import 'package:fmp/plugins/src/plugin_error.dart';

/// 一個插件的原始檔：`manifest.json` 與 esbuild 打包的 `dist/plugin.js`。
class PluginBundle {
  const PluginBundle({required this.manifest, required this.code});

  final String manifest;
  final String code;
}

/// 插件宿主：載入插件、替插件連網、把插件的錯誤轉成錯誤分類。
///
/// manifest 不合格的插件略過並寫 log。每個插件一個 JS 引擎，第一次呼叫時
/// 才建；呼叫超過 `callTimeout` 就關掉引擎（中斷卡住的 JS，brief 事實
/// K11），下一次呼叫重建（architecture〈執行形態〉）。`callTimeout` 要比宿主網路單次請求
/// 的上限（連線 15 秒加讀取 30 秒）長，慢的網路才會以 `network` 回到插件，
/// 不會被當成插件卡住。
///
/// `allowLoopbackMedia` 只給測試：讓串流可以在本機的假 CDN
/// （`http://127.0.0.1`）。release 版給了也沒用。
class PluginHost {
  PluginHost({
    required List<PluginBundle> bundles,
    required Log log,
    HttpClientAdapter? httpAdapter,
    Duration callTimeout = const Duration(seconds: 60),
    @visibleForTesting bool allowLoopbackMedia = false,
  }) : _network = HostNetwork(log: log, adapter: httpAdapter) {
    final plugins = <Plugin>[];
    for (final bundle in bundles) {
      try {
        final manifest = PluginManifest.parse(bundle.manifest);
        if (plugins.any((p) => p.manifest.id == manifest.id)) {
          throw FormatException('duplicate plugin id "${manifest.id}"');
        }
        log.addRedaction(manifest.id, manifest.redaction);
        plugins.add(
          Plugin._(
            manifest,
            bundle.code,
            _network,
            log,
            callTimeout,
            MediaHosts(
              manifest.mediaDomains,
              loopback: allowLoopbackMedia && !kReleaseMode,
            ),
          ),
        );
      } on FormatException catch (e) {
        log.error('Skipped a plugin with a bad manifest: ${e.message}');
      }
    }
    this.plugins = List.unmodifiable(plugins);
  }

  final HostNetwork _network;

  /// 載入成功的插件，順序同傳入的 bundles。
  late final List<Plugin> plugins;

  /// 提供 [ref] 這首曲目的插件；沒有載入這個插件時是 null。
  Plugin? pluginFor(TrackRef ref) =>
      plugins.where((p) => p.manifest.id == ref.pluginId).firstOrNull;

  /// 關掉所有引擎與網路。之後不能再用。
  Future<void> close() async {
    for (final plugin in plugins) {
      await plugin._closeEngine();
    }
    _network.close();
  }
}

/// 插件能力 `search` 的一頁結果。
class SearchResults {
  const SearchResults({required this.tracks, required this.isEnd});

  final List<Track> tracks;

  /// 沒有下一頁了。插件沒給時當成 true，不分頁的插件不會被一直載入。
  final bool isEnd;
}

/// 一個載入的插件。插件能力的方法在插件沒宣告該能力時丟 [Unsupported]；
/// 插件或音源造成的失敗丟 [AppError]，宿主自己的程式錯誤（例如原生庫
/// 載入失敗）照原樣丟出。
class Plugin {
  Plugin._(
    this.manifest,
    this._code,
    this._network,
    this._log,
    this._timeout,
    this._mediaHosts,
  );

  final PluginManifest manifest;
  final String _code;
  final HostNetwork _network;
  final Log _log;
  final Duration _timeout;
  final MediaHosts _mediaHosts;
  Future<JsEngine>? _engine;

  /// 插件能力 `search`：用 [query] 搜尋曲目，取第 [page] 頁（從 1 起）。
  /// [sort] 不在 [PluginManifest.searchSorts] 裡就不傳給插件，插件用自己的
  /// 預設。[page] 小於 1 是程式錯誤，丟 [ArgumentError]。
  Future<SearchResults> search(
    String query, {
    SearchSort? sort,
    int page = 1,
  }) async {
    if (page < 1) throw ArgumentError.value(page, 'page', 'must be at least 1');
    final result = await _invoke(PluginCapability.search, {
      'query': query,
      if (sort != null && manifest.searchSorts.contains(sort))
        'sort': sort.name,
      'page': page,
    });
    return _parse(PluginCapability.search, () {
      final json = result as Map;
      final tracks = json['tracks'] as List;
      return SearchResults(
        tracks: [for (final t in tracks) _track(t as Map)],
        isEnd: switch (json['isEnd']) {
          null => true,
          final bool end => end,
          _ => throw const FormatException('isEnd is not a boolean'),
        },
      );
    });
  }

  /// 插件能力 `resolveStream`：把 [ref] 這首曲目解析成串流。[ref] 要是這個
  /// 插件的曲目（[PluginHost.pluginFor] 找到的），否則是程式錯誤，丟
  /// [ArgumentError]。
  ///
  /// 不在 [PluginManifest.mediaDomains] 的網址丟掉，用剩下的；一個都不剩，或
  /// header 有 [plainHeaders] 以外的，就是這個插件播不了它，丟 [Unsupported]。
  /// [refused] 是媒體伺服器拒絕了上次給的網址，照樣告訴插件。
  Future<AudioStream> resolveStream(
    TrackRef ref, {
    bool refused = false,
  }) async {
    if (ref.pluginId != manifest.id) {
      throw ArgumentError.value(
        ref,
        'ref',
        'belongs to another plugin than ${manifest.id}',
      );
    }
    final result = await _invoke(PluginCapability.resolveStream, {
      'trackId': ref.trackId,
      if (refused) 'refused': true,
    });
    return _parse(PluginCapability.resolveStream, () {
      final json = result as Map;
      final url = Uri.parse(json['url'] as String);
      if (!_isWebUrl(url)) {
        throw const FormatException('url is not an absolute http(s) url');
      }
      final backupUrls = [
        for (final backup in json['backupUrls'] as List? ?? const [])
          Uri.parse(backup as String),
      ];
      if (!backupUrls.every(_isWebUrl)) {
        throw const FormatException(
          'a backup url is not an absolute http(s) url',
        );
      }
      final urls = [url, ...backupUrls].where(_isDeclaredMedia).toList();
      if (urls.isEmpty) throw const Unsupported();
      final headers = json['headers'] as Map? ?? const {};
      for (final name in headers.keys) {
        if (!plainHeaders.contains((name as String).toLowerCase())) {
          _log.warning(
            'plugin ${manifest.id}: blocked a stream with a $name header',
          );
          throw const Unsupported();
        }
      }
      final expiresAtMs = _whole(json['expiresAtMs'], 'expiresAtMs');
      return AudioStream(
        url: urls.first,
        backupUrls: urls.sublist(1),
        mediaHosts: _mediaHosts,
        headers: {
          for (final MapEntry(:key, :value) in headers.entries)
            key as String: value as String,
        },
        expiresAt: expiresAtMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(expiresAtMs, isUtc: true),
        codec: json['codec'] as String?,
        bitrate: _whole(json['bitrate'], 'bitrate'),
        blockedIfRefused: switch (json['blockedIfRefused']) {
          null => false,
          final bool last => last,
          _ => throw const FormatException('blockedIfRefused is not a boolean'),
        },
        segmentBase: switch (json['segmentBase']) {
          null => null,
          final Map base => SegmentBase(
            initialization: ByteRange.parse(base['initialization'] as String),
            index: ByteRange.parse(base['indexRange'] as String),
          ),
          _ => throw const FormatException('segmentBase is not an object'),
        },
      );
    });
  }

  bool _isDeclaredMedia(Uri url) {
    if (_mediaHosts.allows(url)) return true;
    // 只寫主機：不在清單裡的多半是音源的新 CDN，看得到才補得了。
    _log.warning(
      'plugin ${manifest.id}: dropped a media URL on '
      '${url.scheme}://${url.host}, not https on its mediaDomains',
    );
    return false;
  }

  /// 插件能力 `listParts`：列出 [parent] 所屬影片的全部分 P，依順序，每個分 P
  /// 是一首曲目。曲名、時長、網址用分 P 自己的，作者與封面沿用 [parent]；
  /// 播放數與分 P 數不沿用。[parent] 要是這個插件的曲目，否則是程式錯誤，丟
  /// [ArgumentError]。
  Future<List<Track>> listParts(Track parent) async {
    if (parent.ref.pluginId != manifest.id) {
      throw ArgumentError.value(
        parent,
        'parent',
        'belongs to another plugin than ${manifest.id}',
      );
    }
    final result = await _invoke(PluginCapability.listParts, {
      'trackId': parent.ref.trackId,
    });
    return _parse(PluginCapability.listParts, () {
      final parts = (result as Map)['parts'] as List;
      if (parts.isEmpty) throw const FormatException('no parts');
      final tracks = [for (final part in parts) _part(part as Map, parent)];
      if (tracks.map((t) => t.ref).toSet().length != tracks.length) {
        throw const FormatException('duplicate part ids');
      }
      return tracks;
    });
  }

  /// 插件能力 `trackInfo`：[ref] 這首曲目的曲目資訊（ADR 0039）。插件給不了
  /// 的欄位是 null；空白的文字也當成沒給。[ref] 要是這個插件的曲目，否則是
  /// 程式錯誤，丟 [ArgumentError]。
  Future<TrackInfo> trackInfo(TrackRef ref) async {
    if (ref.pluginId != manifest.id) {
      throw ArgumentError.value(
        ref,
        'ref',
        'belongs to another plugin than ${manifest.id}',
      );
    }
    final result = await _invoke(PluginCapability.trackInfo, {
      'trackId': ref.trackId,
    });
    return _parse(PluginCapability.trackInfo, () {
      final json = result as Map;
      final publishedAtMs = _integer(json['publishedAtMs'], 'publishedAtMs');
      return TrackInfo(
        album: _text(json['album']),
        publishedAt: publishedAtMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(publishedAtMs, isUtc: true),
        playCount: _count(json['playCount'], 'playCount'),
        likeCount: _count(json['likeCount'], 'likeCount'),
        commentCount: _count(json['commentCount'], 'commentCount'),
        description: _text(json['description']),
      );
    });
  }

  /// 插件能力 `charts`：[chartId] 那張榜（[PluginManifest.charts]）的前 [limit]
  /// 名，依名次（ADR 0039）。插件給多了只取前 [limit] 名；空的、曲目 id 重複算
  /// 解析失敗。[limit] 小於 1、沒宣告的 [chartId] 是程式錯誤，丟 [ArgumentError]。
  Future<List<Track>> charts(String chartId, {required int limit}) async {
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'must be at least 1');
    }
    if (manifest.capabilities.contains(PluginCapability.charts) &&
        !manifest.charts.any((chart) => chart.id == chartId)) {
      throw ArgumentError.value(chartId, 'chartId', 'not in the manifest');
    }
    final result = await _invoke(PluginCapability.charts, {
      'chartId': chartId,
      'limit': limit,
    });
    return _parse(PluginCapability.charts, () {
      final tracks = [
        for (final t in (result as Map)['tracks'] as List) _track(t as Map),
      ];
      if (tracks.isEmpty) throw const FormatException('empty chart');
      if (tracks.map((t) => t.ref).toSet().length != tracks.length) {
        throw const FormatException('duplicate track ids');
      }
      return tracks.take(limit).toList();
    });
  }

  /// 插件能力 `recommendedPlaylists`：音源推薦的公開歌單，最多 [limit] 張，
  /// id 重複的只留第一張；一張都沒有算解析失敗，不能當成抓到了。[limit] 小於 1
  /// 是程式錯誤，丟 [ArgumentError]。
  Future<List<RemotePlaylist>> recommendedPlaylists({int limit = 30}) async {
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'must be at least 1');
    }
    final result = await _invoke(PluginCapability.recommendedPlaylists, {
      'limit': limit,
    });
    return _parse(PluginCapability.recommendedPlaylists, () {
      final playlists = <RemotePlaylistRef, RemotePlaylist>{};
      for (final json in (result as Map)['playlists'] as List) {
        final playlist = _playlist(json as Map);
        playlists.putIfAbsent(playlist.ref, () => playlist);
      }
      if (playlists.isEmpty) throw const FormatException('no playlists');
      return playlists.values.take(limit).toList();
    });
  }

  /// 插件能力 `readPlaylist`：讀 [ref] 這張歌單的一頁；[pageToken] 是上一頁的
  /// [RemotePlaylistPage.nextPageToken]，沒給讀第一頁。[ref] 要是這個插件的
  /// 歌單，否則是程式錯誤，丟 [ArgumentError]。
  Future<RemotePlaylistPage> readPlaylist(
    RemotePlaylistRef ref, {
    String? pageToken,
  }) async {
    if (ref.pluginId != manifest.id) {
      throw ArgumentError.value(
        ref,
        'ref',
        'belongs to another plugin than ${manifest.id}',
      );
    }
    final result = await _invoke(PluginCapability.readPlaylist, {
      'playlistId': ref.playlistId,
      'pageToken': ?pageToken,
    });
    return _parse(PluginCapability.readPlaylist, () {
      final json = result as Map;
      final playlist = switch (json['playlist']) {
        null => null,
        final Map<dynamic, dynamic> playlist => _playlist(playlist),
        _ => throw const FormatException('playlist is not an object'),
      };
      if (pageToken == null && playlist?.ref != ref) {
        throw const FormatException('the first page is not of this playlist');
      }
      final tracks = json['tracks'] as List;
      if (tracks.length > _maxPageTracks) {
        throw FormatException('${tracks.length} tracks in one page');
      }
      final next = json['nextPageToken'] as String?;
      if (next != null && (next.isEmpty || next.length > _maxTokenLength)) {
        throw FormatException('a page token of ${next.length} characters');
      }
      return RemotePlaylistPage(
        playlist: pageToken == null ? playlist : null,
        tracks: [for (final t in tracks) _shortened(_track(t as Map))],
        unavailableCount:
            _count(json['unavailableCount'], 'unavailableCount') ?? 0,
        nextPageToken: next,
      );
    });
  }

  static const _maxPageTracks = 500;
  static const _maxTokenLength = 16384;
  static const _maxPlaylistIdLength = 256;

  /// 歌單的文字是任何人都能寫的，截到這麼長（Unicode 字元）。
  static const _maxNameLength = 300;
  static const _maxDescriptionLength = 2000;

  static String _short(String text, int length) => text.length <= length
      ? text
      : String.fromCharCodes(text.runes.take(length));

  static Track _shortened(Track t) =>
      t.title.length <= _maxNameLength && t.author.length <= _maxNameLength
      ? t
      : Track(
          ref: t.ref,
          title: _short(t.title, _maxNameLength),
          author: _short(t.author, _maxNameLength),
          duration: t.duration,
          coverUrl: t.coverUrl,
          coverLargeUrl: t.coverLargeUrl,
          playCount: t.playCount,
          partCount: t.partCount,
          url: t.url,
          access: t.access,
        );

  RemotePlaylist _playlist(Map<dynamic, dynamic> json) {
    final id = json['id'] as String;
    if (id.isEmpty || id.length > _maxPlaylistIdLength) {
      throw FormatException('a playlist id of ${id.length} characters');
    }
    String? text(String name, int length) => switch (_text(json[name])) {
      null => null,
      final text => _short(text, length),
    };
    return RemotePlaylist(
      ref: RemotePlaylistRef(pluginId: manifest.id, playlistId: id),
      title:
          text('title', _maxNameLength) ??
          (throw const FormatException('a playlist without a title')),
      author: text('author', _maxNameLength),
      description: text('description', _maxDescriptionLength),
      coverUrl: _webUrl(json['coverUrl'], 'coverUrl'),
      coverLargeUrl: _webUrl(json['coverLargeUrl'], 'coverLargeUrl'),
      trackCount: _count(json['trackCount'], 'trackCount'),
      playCount: _count(json['playCount'], 'playCount'),
      url: _webUrl(json['url'], 'url'),
    );
  }

  /// 選填的文字欄位，去掉頭尾空白；空的當成沒給。
  static String? _text(Object? value) => switch ((value as String?)?.trim()) {
    null || '' => null,
    final text => text,
  };

  /// 選填的整數欄位；不是有限的整數就丟 [FormatException]。
  static int? _integer(Object? value, String name) => switch (value) {
    null => null,
    final num n when n.isFinite && n == n.truncate() => n.toInt(),
    _ => throw FormatException('$name is not an integer'),
  };

  /// 選填的計數欄位：非負整數。
  static int? _count(Object? value, String name) =>
      switch (_integer(value, name)) {
        final int n when n < 0 => throw FormatException('$name is negative'),
        final n => n,
      };

  Track _part(Map<dynamic, dynamic> json, Track parent) {
    final ms = _whole(json['durationMs'], 'durationMs');
    return Track(
      ref: TrackRef(pluginId: manifest.id, trackId: json['id'] as String),
      title: json['title'] as String,
      author: parent.author,
      duration: ms == null ? null : Duration(milliseconds: ms),
      coverUrl: parent.coverUrl,
      coverLargeUrl: parent.coverLargeUrl,
      url: _webUrl(json['url'], 'url'),
    );
  }

  /// 把插件能力的回傳值轉成 Dart 的型別。形狀不對（型別、格式、數字或時間
  /// 超出範圍）時寫 log、丟 [ParseFailure]。FormatException 只記訊息：
  /// `Uri.parse` 的例外會帶整個（簽名過的）網址。
  T _parse<T>(PluginCapability capability, T Function() parse) {
    Never badShape(Object why) {
      _log.warning(
        'plugin ${manifest.id}: ${capability.name} returned a bad shape: $why',
      );
      throw const ParseFailure();
    }

    try {
      return parse();
    } on TypeError catch (e) {
      badShape(e);
    } on FormatException catch (e) {
      badShape(e.message);
    } on ArgumentError catch (e) {
      badShape(e);
    }
  }

  /// 選填的數字欄位，四捨五入成整數；NaN 與無限大不算數字。
  static int? _whole(Object? value, String name) => switch (value) {
    null => null,
    num n when n.isFinite => n.round(),
    _ => throw FormatException('$name is not a finite number'),
  };

  Track _track(Map<dynamic, dynamic> json) {
    final ms = json['durationMs'];
    return Track(
      ref: TrackRef(pluginId: manifest.id, trackId: json['id'] as String),
      title: json['title'] as String,
      author: json['author'] as String,
      duration: ms == null ? null : Duration(milliseconds: (ms as num).round()),
      coverUrl: _webUrl(json['coverUrl'], 'coverUrl'),
      coverLargeUrl: _webUrl(json['coverLargeUrl'], 'coverLargeUrl'),
      playCount: _count(json['playCount'], 'playCount'),
      partCount: switch (json['partCount']) {
        null => null,
        final num n when n.isFinite && n >= 1 && n == n.truncate() => n.toInt(),
        _ => throw const FormatException('partCount is not a positive integer'),
      },
      url: _webUrl(json['url'], 'url'),
      access: TrackAccess.named(json['access'] as String?),
    );
  }

  /// 選填的 http(s) 絕對網址欄位。
  static String? _webUrl(Object? value, String name) => switch (value) {
    null => null,
    final String url when _isWebUrl(Uri.parse(url)) => url,
    _ => throw FormatException('$name is not an http(s) URL'),
  };

  static bool _isWebUrl(Uri url) =>
      url.isAbsolute && const {'http', 'https'}.contains(url.scheme);

  /// 呼叫插件匯出的 [capability] 函式，回傳它 resolve 的值。
  Future<Object?> _invoke(
    PluginCapability capability,
    Map<String, Object?> args,
  ) async {
    final method = capability.name;
    if (!manifest.capabilities.contains(capability)) {
      throw const Unsupported();
    }
    final pending = _engine ??= createPluginEngine(
      code: _code,
      bridge: _bridge,
    );
    final JsValue value;
    try {
      final JsEngine engine;
      try {
        engine = await pending;
      } catch (_) {
        // 建不起來的引擎不留著：下一次呼叫重建，不會一直拿到同一個失敗。
        if (identical(_engine, pending)) _engine = null;
        rethrow;
      }
      value = await engine
          .call(
            module: invokeModule,
            method: 'invoke',
            params: [JsValue.string(method), JsValue.from(args)],
          )
          .timeout(_timeout);
    } on TimeoutException {
      _log.warning(
        'plugin ${manifest.id}: $method timed out after '
        '${_timeout.inMilliseconds}ms; restarting its engine',
      );
      await _retire(pending);
      throw const ParseFailure();
    } on JsError catch (e) {
      _log.error('plugin ${manifest.id}: $method failed in the engine: $e');
      await _retire(pending);
      throw const ParseFailure();
    }
    final result = value.value;
    if (result is Map && result['error'] is Map) {
      final error = result['error'] as Map;
      final code = PluginErrorCode.fromWire(error['code']);
      _log.warning(
        'plugin ${manifest.id}: $method failed with ${code.wire}: '
        '${error['message']}',
      );
      throw code.toAppError();
    }
    return (result as Map)['ok'];
  }

  /// 宿主 API 的單一入口（`fjs.bridge_call`）：依 `op` 分派。失敗交回
  /// `{error: {code, message}}`，JS 端變成 `PluginError`。
  Future<JsResult> _bridge(JsValue value) async {
    final request = value.value;
    try {
      if (request is Map && request['op'] == 'http.request') {
        final headers = request['headers'];
        final body = request['body'];
        if (body is! String?) {
          throw const PluginFailure(
            PluginErrorCode.unsupported,
            'the body must be a string',
          );
        }
        final response = await _network.request(
          manifest,
          '${request['url']}',
          method: '${request['method']}',
          body: body,
          headers: {
            if (headers is Map)
              for (final MapEntry(:key, :value) in headers.entries)
                '$key': '$value',
          },
        );
        return JsResult.ok(
          JsValue.from({'status': response.status, 'body': response.body}),
        );
      }
      throw PluginFailure(
        PluginErrorCode.unsupported,
        'unknown host call ${request is Map ? request['op'] : request}',
      );
    } on PluginFailure catch (e) {
      return JsResult.ok(
        JsValue.from({
          'error': {'code': e.code.wire, 'message': e.message},
        }),
      );
    }
  }

  /// 關掉目前的引擎（宿主關閉時）。
  Future<void> _closeEngine() async {
    if (_engine case final pending?) await _retire(pending);
  }

  /// 關掉 [pending] 建出的引擎，下一次呼叫重建。同一個引擎上好幾個呼叫一起
  /// 失敗時只有第一個會關；之後才失敗的那些，[_engine] 可能已經是別的呼叫
  /// 重建的新引擎，不能動它。
  Future<void> _retire(Future<JsEngine> pending) async {
    if (!identical(_engine, pending)) return;
    _engine = null;
    try {
      await (await pending).close();
    } catch (e) {
      // 中斷卡住的呼叫時，close() 會把被中斷的背景錯誤丟出來（事實 K11）。
      _log.debug('plugin ${manifest.id}: engine closed with: $e');
    }
  }
}
