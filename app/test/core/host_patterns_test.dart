import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/host_patterns.dart';
import 'package:fmp/domain/audio_stream.dart';

void main() {
  final hosts = HostPatterns.parse(['a.example.com', '*.Example.net']);

  for (final (host, matches) in [
    ('a.example.com', true),
    ('A.EXAMPLE.COM', true),
    ('b.a.example.com', false),
    ('x.example.net', true),
    ('x.y.example.net', true),
    ('example.net', false),
    ('evilexample.net', false),
    ('x.example.net.evil.org', false),
    ('x.example.net.', false),
    ('', false),
  ]) {
    test('"$host" ${matches ? 'matches' : 'does not match'}', () {
      expect(hosts.matches(host), matches);
    });
  }

  for (final bad in [
    '*',
    '*.com',
    'a.*.com',
    'a.example.com:443',
    '*.com.tw',
    '*.cloudfront.net',
    '10.0.0.1',
    'printer.lan',
    '[::1]',
  ]) {
    test('$bad is refused', () {
      expect(() => HostPatterns.parse([bad]), throwsFormatException);
    });
  }

  test('one host on a shared CDN is fine', () {
    expect(
      HostPatterns.parse(['a.akamaized.net']).matches('a.akamaized.net'),
      isTrue,
    );
  });

  test('this device needs the switch only tests have', () {
    final local = Uri.parse('http://127.0.0.1:8080/a');
    expect(MediaHosts(hosts).allows(local), isFalse);
    expect(MediaHosts(hosts, loopback: true).allows(local), isTrue);
    expect(
      MediaHosts(hosts, loopback: true).allows(Uri.parse('http://10.0.0.1/a')),
      isFalse,
    );
  });
}
