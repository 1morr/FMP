import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/playback/network_check.dart';

/// 握手走的是 dart:io 的 HttpClient；這裡換掉它連到哪裡，伺服器都在本機。
void main() {
  late ServerSocket server;
  late int port;
  final received = <int>[];
  var connections = 0;

  setUp(() async {
    received.clear();
    connections = 0;
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = server.port;
  });
  tearDown(() => server.close());

  Future<bool> check(NetworkCheck check) => HttpOverrides.runWithHttpOverrides(
    () => check.reaches('api.example.com'),
    _To(port),
  );
  NetworkCheck quick() =>
      NetworkCheck(timeout: const Duration(milliseconds: 300));

  test('something that accepts but is not the host (a login page, a VPN '
      'without a way out) is no network', () async {
    server.listen((s) {
      connections++;
      s.listen((_) => s.write('HTTP/1.1 302 Found\r\n\r\n'), onError: (_) {});
    });
    expect(await check(quick()), isFalse);
    expect(connections, 1);
  });

  test(
    'something that never answers is no network, after the timeout',
    () async {
      server.listen((s) => s.listen(received.addAll, onError: (_) {}));
      final watch = Stopwatch()..start();
      expect(await check(quick()), isFalse);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      // 只有 TLS 的 ClientHello（記錄型別 22），沒有 HTTP。
      expect(received.first, 22);
    },
  );

  test('a refused connection is no network', () async {
    await server.close();
    expect(await check(quick()), isFalse);
  });

  test('one handshake at a time: asking meanwhile shares it', () async {
    server.listen((s) {
      connections++;
      s.listen((_) {}, onError: (_) {});
    });
    final it = quick();
    expect(await Future.wait([check(it), check(it), check(it)]), [
      false, false, false, //
    ]);
    expect(connections, 1);
  });
}

class _To extends HttpOverrides {
  _To(this.port);
  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = ((_) => 'DIRECT')
        ..connectionFactory = (url, _, _) => Future.value(
          ConnectionTask.fromSocket(
            Socket.connect(
              '127.0.0.1',
              port,
            ).then((s) => SecureSocket.secure(s, host: url.host)),
            () {},
          ),
        );
}
