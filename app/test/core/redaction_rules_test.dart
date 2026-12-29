import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/host_patterns.dart';
import 'package:fmp/core/redaction/redact.dart';
import 'package:fmp/core/redaction/redaction_rules.dart';

/// 插件宣告的遮蔽。值都是假的；每一例都再遮一次，結果要一樣。
void main() {
  final google = RedactionRules(
    mediaHosts: HostPatterns.parse(['*.googlevideo.com']),
    mediaParams: ['sig', 'lsig', 'ip', 'ei', 'id'],
    fields: ['visitorData', 'X-Goog-Visitor-Id'],
  );
  final netease = RedactionRules(
    mediaHosts: HostPatterns.parse(['*.music.126.net']),
    mediaPath: true,
  );

  void hides(String name, RedactionRules rules, String text, String expected) =>
      test(name, () {
        final once = redact(text, [rules]);
        expect(once, expected);
        expect(redact(once, [rules]), once);
      });

  const media = 'https://rr1---sn-fake.googlevideo.com/videoplayback';

  group('a signature in the query', () {
    for (final name in ['sig', 'lsig', 'ip', 'ei', 'id']) {
      hides(
        '$name alone',
        google,
        'GET $media?itag=140&$name=FAKE-1.2_3%3D&n=1',
        // 名稱以 sig 結尾時，通用的遮蔽把整個 query 的值都遮掉。
        name.endsWith('sig')
            ? 'GET $media?itag=***&$name=***&n=***'
            : 'GET $media?itag=140&$name=***&n=1',
      );
    }
    hides(
      'the expiry stays',
      google,
      '$media?expire=1767225600&ei=FAKE&ip=192.0.2.1&id=o-FAKE&sig=FAKE',
      '$media?expire=1767225600&ei=***&ip=***&id=***&sig=***',
    );
    hides(
      'in a JSON string with escapes',
      google,
      r'{"url":"https:\/\/a.googlevideo.com\/v?ip=192.0.2.1\u0026id=FAKE"}',
      r'{"url":"https:\/\/a.googlevideo.com\/v?ip=***\u0026id=***"}',
    );
    hides(
      'on a port, in capitals',
      google,
      'HTTPS://A.GOOGLEVIDEO.COM:4483/v?IP=192.0.2.1',
      'HTTPS://A.GOOGLEVIDEO.COM:4483/v?IP=***',
    );
  });

  hides(
    'parameters written into the path',
    google,
    '$media/expire/1767225600/ei/FAKE/ip/192.0.2.1/id/FAKE/sig/FAKE/file.m4a',
    '$media/expire/1767225600/ei/***/ip/***/id/***/sig/***/file.m4a',
  );

  hides(
    'a signature in the path: only the file name stays',
    netease,
    'http://m701.music.126.net/20260101000000/FAKE0123/jdy/obj/FAKE/a.mp3?x=1',
    'http://m701.music.126.net/***/***/***/***/***/a.mp3?x=1',
  );
  hides(
    'a signature in an escaped path',
    netease,
    r'{"url":"http:\/\/m7.music.126.net\/2026\/FAKE\/a.mp3"}',
    r'{"url":"http:\/\/m7.music.126.net\/***\/***\/a.mp3"}',
  );

  test('other hosts are left alone', () {
    for (final url in [
      'https://www.example.com/id/7?id=7&ip=x',
      'https://googlevideo.com.example.org/v?id=7',
    ]) {
      expect(redact(url, [google, netease]), url);
    }
  });

  group('a field anywhere', () {
    hides(
      'JSON',
      google,
      r'{"context":{"client":{"visitorData":"FAKE\"FAKE%3D"}},"id":"a"}',
      '{"context":{"client":{"visitorData":"***"}},"id":"a"}',
    );
    hides(
      'JSON inside a string',
      google,
      r'"{\"visitorData\":\"FAKE\",\"id\":\"a\"}"',
      r'"{\"visitorData\":\"***\",\"id\":\"a\"}"',
    );
    hides(
      'JSON that is not a string',
      google,
      '{"visitorData":{"a":["FAKE"]}}',
      '{"visitorData":"***"}',
    );
    hides(
      'a header',
      google,
      'x-goog-visitor-id: FAKE==\nAccept: a',
      'x-goog-visitor-id: ***\nAccept: a',
    );
    hides(
      'a parameter, on any host',
      google,
      'https://www.example.com/a?visitorData=FAKE&b=1',
      'https://www.example.com/a?visitorData=***&b=1',
    );
  });

  test('rules never show what the common ones hide', () {
    const text =
        'https://a.bilivideo.com/x.m4s?deadline=1767225600&mid=FAKE&upsig=FAKE '
        'Cookie: SESSDATA=FAKE; {"access_token":"FAKE"}';
    final common = redact(text);
    expect(common, isNot(contains('FAKE')));
    expect(redact(text, [google, netease]), common);
  });
}
