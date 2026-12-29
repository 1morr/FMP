import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_http.dart';
import '../support/fjs.dart';

/// 插件解析出的串流只能指向 manifest 的 `mediaDomains`，也不能帶登入憑證；
/// manifest 的 `redact` 宣告的部分不進 log。
void main() {
  late Directory logDir;
  late Log log;
  PluginHost? host;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_media_domains_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
  });
  tearDown(() async {
    await host?.close();
    host = null;
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  Plugin? load(
    String code, {
    Object? mediaDomains = const ['*.cdn.example.com', 'media.example.net'],
    Object? redact,
    FakeHttp? http,
  }) {
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: jsonEncode({
            'id': 'demo',
            'name': 'Demo',
            'version': '1.0.0',
            'capabilities': ['resolveStream'],
            'domains': ['api.example.com'],
            'mediaDomains': ?mediaDomains,
            'redact': ?redact,
          }),
          code: code,
        ),
      ],
      log: log,
      httpAdapter: http ?? FakeHttp((_) => const FakeResponse(404)),
    );
    return host!.plugins.firstOrNull;
  }

  Future<AudioStream> resolve(Plugin plugin) =>
      plugin.resolveStream(const TrackRef(pluginId: 'demo', trackId: 'a'));

  Future<AudioStream> stream(String result) => resolve(
    load('export async function resolveStream() { return $result; }')!,
  );

  Future<String> readLog() async {
    await log.close();
    return File('${logDir.path}/${Log.fileName}').readAsStringSync();
  }

  test('declared hosts pass, on any port', () async {
    final s = await stream('''{
      url: 'https://a.cdn.example.com:4483/x.m4s',
      backupUrls: ['https://MEDIA.example.net/x.m4s'],
    }''');
    expect(s.url.port, 4483);
    expect(s.backupUrls, hasLength(1));
  });

  for (final (name, url) in [
    ('another host', 'https://evil.example.org/FAKE_PATH?sig=FAKE'),
    ('the bare domain under a wildcard', 'https://cdn.example.com/x'),
    ('a host that only ends the same', 'https://evilcdn.example.com/x'),
    ('a declared host in the path', 'https://evil.org/a.cdn.example.com/x'),
    ('a declared host as the user', 'https://a.cdn.example.com@evil.org/x'),
    ('a password in the url', 'https://u:p@a.cdn.example.com/x'),
    ('http', 'http://a.cdn.example.com/x'),
    ('this device', 'http://127.0.0.1:8080/x'),
  ]) {
    test('only $name: the track cannot be played', () async {
      await expectLater(stream("{ url: '$url' }"), throwsA(isA<Unsupported>()));
      final text = await readLog();
      expect(text, contains(Uri.parse(url).host));
      expect(text, isNot(contains('FAKE')));
    });
  }

  test('an undeclared main url gives way to the declared backup', () async {
    final s = await stream('''{
      url: 'https://evil.example.org/x',
      backupUrls: ['https://evil.example.org/y', 'https://b.cdn.example.com/x',
                   'https://c.cdn.example.com/x'],
    }''');
    expect(s.url, Uri.parse('https://b.cdn.example.com/x'));
    expect(s.backupUrls, [Uri.parse('https://c.cdn.example.com/x')]);
    expect(await readLog(), contains('evil.example.org'));
  });

  for (final header in [
    'Cookie',
    'authorization',
    'Proxy-Authorization',
    'X-Csrf-Token',
    'X-Auth-Key',
    'hOsT',
    'Range',
    'X-Anything',
  ]) {
    test('a $header header: the track cannot be played', () async {
      await expectLater(
        stream('''{
          url: 'https://a.cdn.example.com/x',
          headers: { '$header': 'FAKE_SECRET' },
        }'''),
        throwsA(isA<Unsupported>()),
      );
      expect(await readLog(), isNot(contains('FAKE_SECRET')));
    });
  }

  test('the headers a player may need are kept, in any case', () async {
    final s = await stream('''{
      url: 'https://a.cdn.example.com/x',
      headers: { Referer: 'https://www.example.com', Origin: 'https://e.com',
                 'user-agent': 'Mozilla/5.0', ACCEPT: '*/*',
                 'Accept-Language': 'en' },
    }''');
    expect(s.headers, hasLength(5));
  });

  group('a manifest is not loaded', () {
    for (final (name, domains) in [
      ('without mediaDomains', null),
      ('with mediaDomains that is not a list', 'a.example.com'),
      ('with a url', ['https://a.example.com']),
      ('with a public suffix', ['*.com.cn']),
      ('with another public suffix', ['*.co.uk']),
      ('with a shared CDN', ['*.akamaized.net']),
      ('with a bucket host', ['*.s3.amazonaws.com']),
      ('with a regional bucket host', ['*.s3.us-east-1.amazonaws.com']),
      ('with an IP address', ['127.0.0.1']),
      ('with a wildcard over an IP address', ['*.0.0.1']),
      ('with a local name', ['*.localhost']),
      ('with another local name', ['nas.local']),
    ]) {
      test(name, () => expect(load('', mediaDomains: domains), isNull));
    }
    for (final (name, redact) in [
      ('with a redact that is not an object', ['sig']),
      ('with mediaParams that are not names', {'mediaParams': 'sig'}),
      ('with a mediaPath that is not a boolean', {'mediaPath': 'yes'}),
      (
        'with an empty field name',
        {
          'fields': [''],
        },
      ),
    ]) {
      test(name, () => expect(load('', redact: redact), isNull));
    }
  });

  group('the log', () {
    /// 插件失敗時把 [message] 帶進錯誤訊息，宿主會寫進 log。
    Future<String> logging(String message, {Object? redact}) async {
      final plugin = load('''
        export async function resolveStream() {
          throw new PluginError('network', ${jsonEncode(message)});
        }
      ''', redact: redact);
      if (plugin == null) {
        log.warning(message);
      } else {
        await expectLater(resolve(plugin), throwsA(isA<NetworkError>()));
      }
      return readLog();
    }

    test('hides what the manifest declares', () async {
      final text = await logging(
        'https://a.cdn.example.com/v?ip=192.0.2.1&id=FAKE_ID '
        '{"visitorData":"FAKE_VISITOR"}',
        redact: {
          'mediaParams': ['ip', 'id'],
          'fields': ['visitorData'],
        },
      );
      expect(text, contains('a.cdn.example.com/v?ip=***&id=***'));
      expect(text, isNot(contains('192.0.2.1')));
      expect(text, isNot(contains('FAKE')));
    });

    test('still hides the usual secrets when the manifest is broken', () async {
      final text = await logging(
        'https://a.cdn.example.com/v?upsig=FAKE_SIG&mid=FAKE_MID Cookie: FAKE',
        redact: 'broken',
      );
      expect(text, contains('Skipped a plugin with a bad manifest'));
      expect(text, contains('upsig=***'));
      expect(text, isNot(contains('FAKE')));
    });
  });
}
