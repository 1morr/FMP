import 'package:dio/dio.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/plugins/src/manifest.dart';
import 'package:fmp/plugins/src/plugin_error.dart';

/// 插件唯一的連網方式（宿主 API `host.http.request`）。
///
/// - 只放行 https 的 443 埠，且主機要在插件 manifest 的 `domains` 裡；轉址由這裡逐跳
///   跟（最多 [maxRedirects] 次），每一跳都檢查，不讓 dio 自己跟到別的網域。
/// - GET 與 POST，轉址時怎麼換方法照 Fetch 標準；POST 的內容只送到插件給的那台
///   主機，換主機時 header 只留 [plainHeaders]。失敗不重送。
/// - 任何狀態碼都照實交回插件，由插件判斷（例如音源的限流碼）；連不上、
///   逾時才算失敗，丟 [PluginFailure]（代碼 `network`）。
/// - 每個請求與失敗都經 [Log] 寫 log（不含 header 與內容），log 門面負責遮蔽（brief〈錯誤、log 與診斷〉）。
class HostNetwork {
  HostNetwork({required this._log, HttpClientAdapter? adapter})
    : _dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
          followRedirects: false,
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
        ),
      ) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  static const maxRedirects = 5;

  final Log _log;
  final Dio _dio;

  /// 替 [plugin] 發 [method]（`GET` 或 `POST`），[body] 以 UTF-8 送出。回傳最後
  /// 一跳的狀態碼與內文。
  Future<({int status, String body})> request(
    PluginManifest plugin,
    String url, {
    String method = 'GET',
    Map<String, String> headers = const {},
    String? body,
  }) async {
    _checkRequest(method, headers, body);
    var uri = Uri.tryParse(url);
    final sent = {...headers};
    if (body != null && !_has(sent, 'content-type')) {
      sent['content-type'] = 'text/plain;charset=UTF-8';
    }
    for (var hop = 0; ; hop++) {
      _checkAllowed(plugin, uri);
      final watch = Stopwatch()..start();
      final Response<String> response;
      try {
        response = await _dio.requestUri<String>(
          uri!,
          data: body,
          options: Options(method: method, headers: sent),
        );
      } on DioException catch (e) {
        _log.warning(
          'plugin ${plugin.id}: $method $uri failed: ${e.type.name}',
        );
        throw PluginFailure(PluginErrorCode.network, e.type.name);
      }
      final status = response.statusCode ?? 0;
      _log.debug(
        'plugin ${plugin.id}: $method $uri -> $status '
        'in ${watch.elapsedMilliseconds}ms',
      );
      final location = response.headers.value('location');
      if (!_redirects.contains(status) || location == null) {
        return (status: status, body: response.data ?? '');
      }
      if (hop == maxRedirects) {
        _log.warning('plugin ${plugin.id}: too many redirects from $url');
        throw const PluginFailure(
          PluginErrorCode.network,
          'too many redirects',
        );
      }
      final next = uri.resolve(location);
      if (method == 'POST' && !_keepsMethod.contains(status)) {
        method = 'GET';
        body = null;
        sent.removeWhere((name, _) => name.toLowerCase() == 'content-type');
      }
      if (next.host != uri.host) {
        _checkAllowed(plugin, next);
        if (method == 'POST') {
          _log.warning(
            'plugin ${plugin.id}: did not send the POST on to ${next.host}',
          );
          throw const PluginFailure(
            PluginErrorCode.network,
            'a POST was redirected to another host',
          );
        }
        sent.removeWhere(
          (name, _) => !plainHeaders.contains(name.toLowerCase()),
        );
      }
      uri = next;
    }
  }

  /// 插件寫錯的請求；連線的長度與主機由宿主管，插件自己給會和實際送的不一樣。
  static void _checkRequest(
    String method,
    Map<String, String> headers,
    String? body,
  ) {
    final problem = switch (method) {
      'GET' when body != null => 'a GET has no body',
      'GET' || 'POST' =>
        _managed
            .where((name) => _has(headers, name))
            .map((name) => 'the host sets the $name header')
            .firstOrNull,
      _ => 'the method must be GET or POST',
    };
    if (problem != null) {
      throw PluginFailure(PluginErrorCode.unsupported, problem);
    }
  }

  static bool _has(Map<String, String> headers, String name) =>
      headers.keys.any((key) => key.toLowerCase() == name);

  void _checkAllowed(PluginManifest plugin, Uri? uri) {
    // 只放行預設的 443 埠：manifest 宣告的是網域，不是任意連接埠。
    if (uri != null &&
        uri.scheme == 'https' &&
        uri.port == 443 &&
        plugin.allowsHost(uri.host)) {
      return;
    }
    final target = uri == null
        ? 'an invalid URL'
        : '${uri.scheme}://${uri.host}';
    _log.warning('plugin ${plugin.id}: blocked a request to $target');
    throw PluginFailure(
      PluginErrorCode.domainNotAllowed,
      '$target is not https on a domain in the manifest',
    );
  }

  void close() => _dio.close(force: true);
}

const _redirects = {301, 302, 303, 307, 308};

/// 這兩種轉址照原本的方法與內容再送一次（RFC 9110 §15.4）。
const _keepsMethod = {307, 308};

/// 不會帶憑證、可以給別台主機的 header（小寫）：媒體請求與換主機的轉址只收這些。
/// 用白名單：憑證的 header 名稱各家自訂，列不完。
const plainHeaders = {
  'user-agent',
  'referer',
  'origin',
  'accept',
  'accept-language',
};

const _managed = ['host', 'content-length', 'transfer-encoding', 'connection'];
