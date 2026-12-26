import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'no_network.dart';

void main() {
  test('a plain test cannot open a real HTTP connection', () async {
    await expectLater(
      () async =>
          (await HttpClient().getUrl(Uri.parse('https://example.com'))).close(),
      throwsA(isA<NetworkAccessInTest>()),
    );
  });

  testWidgets('a widget test cannot open one either', (tester) async {
    // flutter_test 的 binding 自己會裝一個回 400 的假 HttpClient；
    // 我們要的是直接報錯，而不是讓程式拿到一個看似正常的回應。
    expect(() => HttpClient(), throwsA(isA<NetworkAccessInTest>()));
    await tester.pumpWidget(const SizedBox());
  });

  test('live tests can still build a real client', () {
    // 只建立 client，不連線；真的連網在 `live` tag 的測試裡。
    final client = realHttpClient();
    addTearDown(client.close);
    expect(client, isNotNull);
    expect(() => HttpClient(), throwsA(isA<NetworkAccessInTest>()));
  });

  test('with allowLoopback only 127.0.0.1 can be reached', () async {
    installNoNetworkGuard(allowLoopback: true);
    addTearDown(installNoNetworkGuard);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) => request.response.close());
    final client = HttpClient();
    addTearDown(client.close);

    final request = await client.get('127.0.0.1', server.port, '/');
    expect((await request.close()).statusCode, HttpStatus.ok);
    await expectLater(
      () => client.getUrl(Uri.parse('http://example.com')),
      throwsA(isA<NetworkAccessInTest>()),
    );
  });
}
