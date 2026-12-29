import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_http.dart';
import '../support/fjs.dart';

/// 宿主 API `host.http.request` 的 POST 與轉址（照 Fetch API）：測試用的插件跑在
/// 真的 fjs 引擎裡，網路換成 [FakeHttp]。
void main() {
  late Directory logDir;
  late Log log;
  PluginHost? host;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_plugin_post_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
  });
  tearDown(() async {
    await host?.close();
    host = null;
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  /// 插件發 [request]（JS 的物件），回傳它看到的：`<狀態碼> <內文>` 或錯誤代碼。
  Future<String> send(String request, FakeHttp http) async {
    final h = host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: jsonEncode({
            'id': 'demo',
            'name': 'Demo',
            'version': '1.0.0',
            'capabilities': ['search'],
            'domains': ['api.example.com', 'other.example.com'],
          }),
          code:
              '''
            export async function search() {
              let title;
              try {
                const res = await host.http.request($request);
                title = res.status + ' ' + res.body;
              } catch (e) {
                title = e.code;
              }
              return { tracks: [{ id: 'a', title, author: '' }] };
            }
          ''',
        ),
      ],
      log: log,
      httpAdapter: http,
    );
    return (await h.plugins.single.search('q')).tracks.single.title;
  }

  FakeHttp answering([int status = 200]) =>
      FakeHttp((_) => FakeResponse(status, 'ok'));

  test(
    'a form POST goes out as given, and the plugin sees the status',
    () async {
      final http = answering(429);
      expect(
        await send('''{
        url: 'https://api.example.com/search',
        method: 'POST',
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
          'User-Agent': 'Demo/1.0',
          Cookie: 'os=pc',
        },
        body: 's=%E6%AD%8C&limit=30',
      }''', http),
        '429 ok',
      );
      final sent = http.requests.single;
      expect(sent.method, 'POST');
      expect(http.bodies.single, 's=%E6%AD%8C&limit=30');
      expect(sent.headers['content-type'], 'application/x-www-form-urlencoded');
      expect(sent.headers['User-Agent'], 'Demo/1.0');
      expect(sent.headers['Cookie'], 'os=pc');
    },
  );

  test('a JSON POST keeps its text byte for byte', () async {
    final http = answering();
    await send('''{
      url: 'https://api.example.com/player',
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ query: '歌', n: 1 }),
    }''', http);
    expect(http.bodies.single, '{"query":"歌","n":1}');
    expect(http.requests.single.headers['content-type'], 'application/json');
  });

  test('a POST without a content type is plain text, like fetch', () async {
    final http = answering();
    await send(
      "{ url: 'https://api.example.com/', method: 'POST', body: 'x' }",
      http,
    );
    expect(
      http.requests.single.headers['content-type'],
      'text/plain;charset=UTF-8',
    );
  });

  test('without a method it is a GET', () async {
    final http = answering();
    expect(await send("{ url: 'https://api.example.com/' }", http), '200 ok');
    expect(http.requests.single.method, 'GET');
    expect(http.bodies.single, isEmpty);
  });

  for (final (name, request) in [
    ('another method', "method: 'PUT', body: 'x'"),
    ('a GET with a body', "body: 'x'"),
    ('a body that is not text', "method: 'POST', body: { a: 1 }"),
    ('a Host header', "headers: { host: 'evil.example.net' }"),
    ('a Content-Length header', "headers: { 'Content-Length': '1' }"),
  ]) {
    test('$name is refused without a request', () async {
      final http = answering();
      expect(
        await send("{ url: 'https://api.example.com/', $request }", http),
        'unsupported',
      );
      expect(http.requests, isEmpty);
    });
  }

  test('a POST to a domain the manifest does not list is blocked', () async {
    final http = answering();
    expect(
      await send(
        "{ url: 'https://evil.example.net/', method: 'POST', body: 'x' }",
        http,
      ),
      'domain_not_allowed',
    );
    expect(http.requests, isEmpty);
  });

  test('a POST that fails is not sent again', () async {
    final http = FakeHttp((r) => throw const SocketException('gone'));
    expect(
      await send(
        "{ url: 'https://api.example.com/', method: 'POST', body: 'x' }",
        http,
      ),
      'network',
    );
    expect(http.requests, hasLength(1));
  });

  group('a redirected POST', () {
    FakeHttp redirecting(int status, String location) => FakeHttp(
      (r) => r.uri.path == '/start'
          ? FakeResponse(status, '', {
              'location': [location],
            })
          : const FakeResponse(200, 'done'),
    );
    const post = '''{
      url: 'https://api.example.com/start',
      method: 'POST',
      headers: {
        'Content-Type': 'application/json', Cookie: 'a=1',
        Authorization: 'Basic x', Accept: 'text/html', 'X-Auth-Key': 'k',
        'X-Goog-Visitor-Id': 'v', 'User-Agent': 'Demo/1.0',
      },
      body: 'secret',
    }''';

    for (final status in [301, 302, 303]) {
      test('$status becomes a GET without the body', () async {
        final http = redirecting(status, '/next');
        expect(await send(post, http), '200 done');
        expect(http.requests.last.method, 'GET');
        expect(http.bodies.last, isEmpty);
        expect(http.requests.last.headers, isNot(contains('content-type')));
        expect(http.requests.last.headers['Cookie'], 'a=1');
      });
    }

    for (final status in [307, 308]) {
      test('$status on the same host sends the body again', () async {
        final http = redirecting(status, '/next');
        expect(await send(post, http), '200 done');
        expect(http.requests.last.method, 'POST');
        expect(http.bodies.last, 'secret');
      });

      test('$status to another host fails: the body stays here', () async {
        final http = redirecting(status, 'https://other.example.com/next');
        expect(await send(post, http), 'network');
        expect(http.requests, hasLength(1));
      });

      test('$status to another host fails without a body too', () async {
        final http = redirecting(status, 'https://other.example.com/next');
        expect(
          await send(
            "{ url: 'https://api.example.com/start', method: 'POST' }",
            http,
          ),
          'network',
        );
        expect(http.requests, hasLength(1));
      });
    }

    test('to another host keeps only the plain headers', () async {
      final http = redirecting(302, 'https://other.example.com/next');
      expect(await send(post, http), '200 done');
      final headers = http.requests.last.headers;
      expect(headers['Accept'], 'text/html');
      expect(headers['User-Agent'], 'Demo/1.0');
      for (final name in [
        'Cookie',
        'Authorization',
        'X-Auth-Key',
        'X-Goog-Visitor-Id',
      ]) {
        expect(headers, isNot(contains(name)));
      }
    });

    test('to a domain the manifest does not list is blocked', () async {
      final http = redirecting(302, 'https://evil.example.net/next');
      expect(await send(post, http), 'domain_not_allowed');
      expect(http.requests, hasLength(1));
    });
  });

  test('the log has the method and the status, never the body', () async {
    await send('''{
      url: 'https://api.example.com/login?x=1',
      method: 'POST',
      body: 'FAKE_BODY',
    }''', answering());
    await log.close();
    final text = File('${logDir.path}/${Log.fileName}').readAsStringSync();
    expect(text, contains('POST https://api.example.com/login?x=1 -> 200'));
    expect(text, isNot(contains('FAKE_BODY')));
  });
}
