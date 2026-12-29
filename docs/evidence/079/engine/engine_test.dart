// 票 079：兩種寫法在真的 fjs 引擎（QuickJS-NG，和 App 同一套建法）裡的載入時間、
// 記憶體與解析時間。宿主還沒有 POST（票 077），這裡的 bridge 是假宿主：真的送出去。
//
// 在 app/ 裡跑（先在 youtubejs/ 跑過 npm ci 與 node build.mjs）：
//   flutter test ../docs/evidence/079/engine/engine_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:fjs/fjs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/plugins/src/js_engine.dart';

import '../../../../app/test/support/fjs.dart';

const _dist = '../docs/evidence/079/youtubejs/dist';

void main() {
  setUpAll(loadFjsForTests);

  for (final name in ['direct', 'youtubejs.min', 'youtubejs-no-meriyah.min']) {
    test(name, () async {
      final code = File('$_dist/$name.js').readAsStringSync();
      final client = HttpClient();
      var httpMs = 0;
      var requests = <String>[];

      Future<JsResult> bridge(JsValue value) async {
        final req = value.value as Map;
        final url = Uri.parse(req['url'] as String);
        final watch = Stopwatch()..start();
        final request = await client.openUrl(req['method'] as String, url);
        (req['headers'] as Map).forEach((k, v) => request.headers.set('$k', '$v'));
        final body = utf8.encode(req['body'] as String);
        if (body.isNotEmpty) {
          request.contentLength = body.length;
          request.add(body);
        }
        final response = await request.close();
        final text = await utf8.decodeStream(response);
        httpMs += watch.elapsedMilliseconds;
        requests.add('${req['method']} ${url.path} ${response.statusCode}');
        return JsResult.ok(JsValue.from({'status': response.statusCode, 'body': text}));
      }

      final loads = <int>[];
      late JsEngine engine;
      for (var i = 0; i < 6; i++) {
        final watch = Stopwatch()..start();
        engine = await createPluginEngine(code: code, bridge: bridge);
        // 模組第一次被 import 才執行，所以叫一個不存在的函式逼它載入。
        await engine.call(module: invokeModule, method: 'invoke', params: [const JsValue.string('none'), JsValue.from(<String, Object?>{})]);
        loads.add(watch.elapsedMilliseconds);
        if (i < 5) await engine.close();
      }
      final usage = await engine.memoryUsage();
      // ignore: avoid_print
      print('$name: load ms (first is cold) $loads, memory ${usage.memoryUsedSize}');

      Future<void> run(String method, Map<String, Object?> args) async {
        httpMs = 0;
        requests = [];
        final watch = Stopwatch()..start();
        final value = await engine.call(module: invokeModule, method: 'invoke', params: [JsValue.string(method), JsValue.from(args)]);
        final total = watch.elapsedMilliseconds;
        final result = value.value as Map;
        final ok = result['ok'] as Map?;
        final what = ok == null
            ? 'ERROR ${result['error']}'
            : ok['tracks'] != null
            ? 'tracks=${(ok['tracks'] as List).length}'
            : 'client=${ok['client']} codec=${ok['codec']} ${ok['bitrate']} ${ok['segmentBase']} url=${Uri.parse(ok['url'] as String).host.isEmpty ? 'none' : 'https://***'}';
        // ignore: avoid_print
        print('$name: $method total=${total}ms http=${httpMs}ms js+bridge=${total - httpMs}ms $requests $what');
      }

      // 去掉 meriyah 的那份只量載入與一次解析，少送請求。
      await run('resolveStream', {'trackId': 'dQw4w9WgXcQ'});
      if (!name.contains('no-meriyah')) {
        await run('resolveStream', {'trackId': '0wCBO6iRuTA'});
        await run('search', {'query': 'never gonna give you up'});
      }
      if (name == 'youtubejs.min') await run('resolveStream', {'trackId': 'dQw4w9WgXcQ', 'only': 'IOS_PRODUCER'});
      if (name == 'direct') await run('resolveStream', {'trackId': 'XqZsoesa55w'});
      final after = await engine.memoryUsage();
      // ignore: avoid_print
      print('$name: memory after ${after.memoryUsedSize}');
      await engine.close();
      client.close(force: true);
    });
  }
}
