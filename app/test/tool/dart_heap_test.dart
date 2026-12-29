import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/dart_heap.dart';

/// 量測工具怎麼看 VM service 的回覆：不是它要的那一種，就不能當成回收過、讀到了。
void main() {
  late HttpServer server;
  late String uri;

  /// 每個方法回什麼；沒列的回正常的。
  late Map<String, Object?> answers;
  late List<String> asked;

  setUp(() async {
    asked = [];
    answers = {
      'getVM': {
        'type': 'VM',
        'isolates': [
          {'type': '@Isolate', 'id': 'i1', 'isolateGroupId': 'g1'},
          {'type': '@Isolate', 'id': 'i2', 'isolateGroupId': 'g1'},
          {'type': '@Isolate', 'id': 'i3', 'isolateGroupId': 'g2'},
        ],
        'isolateGroups': [
          {'type': '@IsolateGroup', 'id': 'g1'},
          {'type': '@IsolateGroup', 'id': 'g2'},
        ],
      },
      '_collectAllGarbage': {'type': 'Success'},
      'getIsolateGroupMemoryUsage': {
        'type': 'MemoryUsage',
        'heapUsage': 1500000,
      },
    };
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    uri = 'ws://127.0.0.1:${server.port}/s3cretTok_en=/ws';
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((message) {
        final call = jsonDecode(message as String) as Map<String, Object?>;
        asked.add('${call['method']}');
        socket.add(
          jsonEncode({'id': call['id'], 'result': answers[call['method']]}),
        );
      });
    });
  });
  tearDown(() => server.close(force: true));

  Future<DartHeap> open() async {
    final heap = await DartHeap.open(uri);
    addTearDown(heap.close);
    return heap;
  }

  test('collects each isolate group once and adds up their heaps', () async {
    final heap = await open();
    await heap.collect();
    expect(asked.where((m) => m == '_collectAllGarbage'), hasLength(2));
    expect(await heap.usedMegabytes(), 3);
  });

  for (final (name, answer) in [
    ('an isolate that is gone', {'type': 'Sentinel', 'kind': 'Collected'}),
    ('an answer of another kind', {'type': 'Event'}),
    ('an answer without a kind', <String, Object?>{}),
  ]) {
    test('$name is not a collection, nor a reading', () async {
      final heap = await open();
      answers['_collectAllGarbage'] = answer;
      await expectLater(heap.collect(), throwsStateError);
      answers['getIsolateGroupMemoryUsage'] = answer;
      await expectLater(heap.usedMegabytes(), throwsStateError);
      answers['getVM'] = answer;
      await expectLater(heap.collect(), throwsStateError);
      await expectLater(heap.usedMegabytes(), throwsStateError);
    });
  }

  test('nothing to collect is not a collection', () async {
    final heap = await open();
    answers['getVM'] = {
      'type': 'VM',
      'isolates': <Object>[],
      'isolateGroups': <Object>[],
    };
    await expectLater(heap.collect(), throwsStateError);
    await expectLater(heap.usedMegabytes(), throwsStateError);
  });

  test('a refused handshake does not print the way in', () async {
    final refusing = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => refusing.close(force: true));
    refusing.listen((request) {
      request.response.statusCode = HttpStatus.forbidden;
      request.response.close();
    });
    final error = await DartHeap.open(
      'ws://127.0.0.1:${refusing.port}/s3cretTok_en=/ws',
    ).then<Object?>((_) => null, onError: (Object e) => e);
    expect('$error', isNot(contains('s3cretTok_en')));
    expect('$error', contains('***'));
  });

  test('the way in is hidden however it is written', () {
    for (final text in [
      'http://127.0.0.1:1/s3cretTok_en=/ws#',
      '/s3cretTok_en=/',
      's3cretTok_en%3D',
    ]) {
      final hidden = hideService(text, uri);
      expect(hidden, isNot(contains('s3cretTok_en')));
      expect(hidden, contains('***'));
    }
    expect(hideService('nothing here', null), 'nothing here');
  });
}
