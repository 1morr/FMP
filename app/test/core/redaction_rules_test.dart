import 'dart:convert';
import 'dart:math';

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

  group('names written another way', () {
    /// 遮完還是同樣形狀的 JSON，而且沒有假值。
    void hidesJson(String name, String text) => test(name, () {
      final once = redact(text, [google, netease]);
      expect(once, isNot(contains('FAKE')));
      expect(once, isNot(contains('192.0.2.1')));
      expect(redact(once, [google, netease]), once);
      Object? shape(Object? v) => switch (v) {
        final Map<String, Object?> m => {
          for (final e in m.entries) e.key: shape(e.value),
        },
        final String s when s.startsWith('{') => shape(jsonDecode(s)),
        _ => '',
      };
      expect(shape(jsonDecode(once)).toString(), isNotEmpty);
    });

    hidesJson('a unicode escape in a key', r'{"visitor\u0044ata":"FAKE"}');
    hidesJson('in a common key', r'{"access\u005ftoken":"FAKE","a":1}');
    hidesJson(
      'in a key inside a string',
      r'{"body":"{\"visitor\\u0044ata\":\"FAKE\",\"a\":1}"}',
    );
    hidesJson(
      'two strings deep',
      r'{"a":"{\"b\":\"{\\\"visitorData\\\":\\\"FAKE\\\"}\"}"}',
    );
    hidesJson(
      'escapes in a url',
      r'{"url":"https:\u002F\u002Fa.googlevideo.com\u002Fv?i\u0070\u003d192.0.2.1'
          r'\u0026i%64=FAKE\u003dFAKE\u0026s%69g=FAKE"}',
    );
    hidesJson(
      'a signed path with escaped slashes',
      r'{"url":"https:\u002F\u002Fm7.music.126.net\u002F2026\u002FFAKE\u002Fa.mp3"}',
    );
    hides(
      'percent encoding in the query',
      google,
      '$media?%69d=FAKE&%49P=192.0.2.1&n=1',
      '$media?%69d=***&%49P=***&n=1',
    );
    hides(
      'percent encoding in the path',
      google,
      '$media/%69d/FAKE/a.m4a',
      '$media/%69d/***/a.m4a',
    );
    hides(
      'percent encoding in a field',
      google,
      'https://www.example.com/a?visitor%44ata=FAKE&b=1',
      'https://www.example.com/a?visitor%44ata=***&b=1',
    );
    hides(
      'percent encoding in a common name',
      google,
      'POST access%5Ftoken=FAKE&b=1',
      'POST access%5Ftoken=***&b=1',
    );
  });

  for (final equals in ['=', r'\u003d']) {
    test('a bearer token behind $equals does not stay', () {
      expect(
        redact('auth_token${equals}Bearer FAKEFAKE next'),
        isNot(contains('FAKE')),
      );
    });
  }

  // 比「長四倍要花幾倍時間」，不看秒數：機器忙的時候絕對時間不準。線性約 4 倍，
  // 每個字都從頭再掃一次的話是 16 倍。兩種長度輪流量，各取最快的一次；還不像線性
  // 就再量，最多十五輪：別的程式搶走 CPU 只會讓單次變慢，真的 16 倍再量也是 16 倍。
  double timesSlower(String Function(int length) text) {
    int once(String text) {
      final watch = Stopwatch()..start();
      redact(text, [google, netease]);
      return watch.elapsedMicroseconds;
    }

    final (short, long) = (text(1), text(4));
    var (shortest, longest) = (once(short), once(long));
    // 太快的量不準，至少當成 2 毫秒。
    double ratio() => longest / max(shortest, 2000);
    for (var i = 1; i < 15 && (i < 3 || ratio() > 6); i++) {
      shortest = min(shortest, once(short));
      longest = min(longest, once(long));
    }
    return ratio();
  }

  group('long text does not make it slow', () {
    for (final (name, text) in <(String, String Function(int))>[
      ('a long key', (n) => 'GET $media?${'a' * (7500 * n)}%3A=1 done'),
      ('plain text', (n) => '一般文字 plain text, a: b=c. ' * (4000 * n)),
      ('backslashes', (n) => r'\' * (25000 * n)),
      ('backslashes and a field', (n) => 'visitorData ${r'\' * (25000 * n)}"'),
      ('escapes', (n) => r'\u0041' * (5000 * n)),
      ('percent escapes', (n) => '%41' * (7500 * n)),
      ('percent escapes with equals', (n) => '%41=' * (7500 * n)),
      ('spaces', (n) => '${' ' * (12500 * n)}='),
    ]) {
      test(name, () => expect(timesSlower(text), lessThan(9)));
    }
  });

  test('a field whose quotes are escaped unevenly', () {
    final text = jsonEncode({
      'body': r'{\"visitorData":"FAKE_VALUE","field":3}',
    });
    expect(redact(text, [google]), isNot(contains('FAKE')));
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
