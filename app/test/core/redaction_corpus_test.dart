import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/host_patterns.dart';
import 'package:fmp/core/redaction/redact.dart';
import 'package:fmp/core/redaction/redaction_rules.dart';

/// 遮蔽的第二步不會讓第一步遮掉的值再出現：真的長相的 log 加上固定 seed 的變形，
/// 每個假值有自己的編號，逐一核對。
void main() {
  final rules = [
    RedactionRules(
      mediaHosts: HostPatterns.parse(['*.bilivideo.com', '*.googlevideo.com']),
      mediaParams: ['sig', 'lsig', 'ip', 'ei', 'id', 'mid', 'upsig'],
      fields: ['visitorData', 'X-Goog-Visitor-Id'],
    ),
    RedactionRules(
      mediaHosts: HostPatterns.parse(['*.music.126.net']),
      mediaPath: true,
    ),
  ];

  // `@` 換成有編號的假值。
  const seeds = [
    'GET https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/1/2/a.m4s'
        '?e=@&deadline=1767225600&mid=@&oi=@&upsig=@&bw=1 -> 200 in 5ms',
    'https://rr1---sn-a.googlevideo.com/videoplayback?expire=1767225600&ei=@'
        '&ip=@&id=@&itag=140&sig=@&lsig=@',
    'https://a.googlevideo.com/videoplayback/ei/@/ip/@/id/@/sig/@/file.m4a',
    'http://m701.music.126.net/20260101/@/jdy/obj/@/a.mp3 失敗',
    'Cookie: SESSDATA=@; bili_jct=@; DedeUserID=1\nAccept: */*',
    'Authorization: Bearer @\nX-Goog-Visitor-Id: @\n再試一次',
    'DioException [bad response]: token=Bearer @ (status 403)',
    '{"code":0,"access_token":"@","data":{"title":"歌","visitorData":"@"}}',
    '{"visitorData":{"a":["@","@"]},"csrf":"@","n":[1,2]}',
    r'plugin demo: search failed with internal: {\"visitorData":"@","field":3}',
    r'{"url":"https:\/\/a.googlevideo.com\/v?ip=@\u0026id=@\u0026sig=@"}',
    r'{"url":"https:\u002F\u002Fa.googlevideo.com\u002Fv?i%64\u003d@\u0026ip=@"}',
    r'{"visitor\u0044ata":"@","access\u005ftoken":"@"}',
    'POST access%5Ftoken=@&visitor%44ata=@&page=1',
    'FormatException: Unexpected character (at 3) {token: @, id: 3}',
  ];
  const noise = [
    '"', r'\"', r'\\\"', r'\', "'", '{', '}', '[', ']', ':', '=', '&', ',', //
    ' ', '\n', r'\u0026', r'\u003d', '%3D', '%', '/', '?', '#', 'Bearer ',
    'token', 'sig=', '"visitorData":', '***',
  ];

  String numbered(String seed) {
    var n = 0;
    return seed.replaceAllMapped('@', (_) => 'FAKE${1000 + n++}');
  }

  final values = RegExp(r'FAKE\d{4}');
  Set<String> left(String text) => {
    for (final m in values.allMatches(text)) m[0]!,
  };

  void check(String text) {
    final first = redactPlainNames(text, rules);
    final whole = redact(text, rules);
    expect(left(first).containsAll(left(whole)), isTrue, reason: text);
    expect(redact(whole, rules), whole, reason: text);
  }

  List<String> wrapped(String text) => [
    text,
    jsonEncode({'body': text}),
    'failed: ${jsonEncode({
      'e': jsonEncode({'body': text}),
    })}',
  ];

  for (final (i, seed) in seeds.indexed) {
    test('line $i has no value left, however it is wrapped', () {
      for (final text in wrapped(numbered(seed))) {
        check(text);
      }
      expect(left(redact(numbered(seed), rules)), isEmpty);
    });
  }

  test('JSON stays readable', () {
    for (final seed in seeds.where((s) => s.startsWith('{'))) {
      for (final text in wrapped(numbered(seed)).take(2)) {
        final before = jsonDecode(text) as Map;
        final after = jsonDecode(redact(text, rules)) as Map;
        expect(after.keys, before.keys, reason: text);
      }
    }
  });

  test('nor does damaged text bring a value back', () {
    final random = Random(77);
    final texts = [for (final s in seeds) ...wrapped(numbered(s))];
    for (var i = 0; i < 15000; i++) {
      var text = texts[random.nextInt(texts.length)];
      for (var k = 1 + random.nextInt(5); k > 0; k--) {
        final at = random.nextInt(text.length + 1);
        final to = min(text.length, at + random.nextInt(4));
        final insert = random.nextBool()
            ? noise[random.nextInt(noise.length)]
            : '';
        text = text.replaceRange(at, to, insert);
        if (text.isEmpty) break;
      }
      check(text);
    }
  });
}
