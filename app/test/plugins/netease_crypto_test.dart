import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/plugins/plugins.dart';

import '../support/fake_http.dart';
import '../support/fjs.dart';

/// netease 插件自己寫的 MD5 與 AES-128-ECB，用公開的測試向量驗。跑的是提交的打包
/// 產物、在真的引擎裡：在它後面接一個借 `listParts` 當出口的函式，標題就是結果。
void main() {
  late Directory logDir;
  late Log log;
  late PluginHost host;

  setUpAll(loadFjsForTests);
  setUp(() async {
    logDir = Directory.systemTemp.createTempSync('fmp_netease_crypto_');
    log = await Log.open(logDir, minimumLevel: LogLevel.debug);
    host = PluginHost(
      bundles: [
        PluginBundle(
          manifest: '''
            {"id": "crypto", "name": "Crypto", "version": "1.0.0",
             "capabilities": ["listParts"], "domains": ["example.com"]}''',
          code:
              '${File('plugins/netease/dist/plugin.js').readAsStringSync()}\n'
              r'''
              const unhex = (s) => (s.match(/../g) ?? []).map((b) => parseInt(b, 16));
              export async function listParts({ trackId }) {
                const [op, a, b] = trackId.split('|');
                const title = {
                  md5: () => hex(md5(utf8Bytes(a))),
                  aes: () => hex(aes128EcbEncrypt(unhex(a), unhex(b))),
                  eapi: () => eapiForm(a, JSON.parse(b)),
                }[op]();
                return { parts: [{ id: trackId, title }] };
              }''',
        ),
      ],
      log: log,
      httpAdapter: FakeHttp((_) => const FakeResponse(404)),
    );
  });
  tearDown(() async {
    await host.close();
    await log.close();
    logDir.deleteSync(recursive: true);
  });

  Future<String> run(String call) async => (await host.plugins.single.listParts(
    Track(
      ref: TrackRef(pluginId: 'crypto', trackId: call),
      title: '',
      author: '',
    ),
  )).single.title;

  // RFC 1321 附錄 A.5 的整套。
  for (final (text, digest) in const [
    ('', 'd41d8cd98f00b204e9800998ecf8427e'),
    ('a', '0cc175b9c0f1b6a831c399e269772661'),
    ('abc', '900150983cd24fb0d6963f7d28e17f72'),
    ('message digest', 'f96b697d7cb7938d525a2f31aaf161d0'),
    ('abcdefghijklmnopqrstuvwxyz', 'c3fcd3d76192e4007dfb496cca67e13b'),
    (
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789',
      'd174ab98d277d9f5a5611c2c9f419d9f',
    ),
    (
      '1234567890123456789012345678901234567890'
          '1234567890123456789012345678901234567890',
      '57edf4a22be3c955ac49da2e2107b67a',
    ),
  ]) {
    test('MD5 of "$text"', () async {
      expect(await run('md5|$text'), digest);
    });
  }

  // 補位另外加一段，所以只比標準給的那幾段。
  test('AES-128 of FIPS 197 appendix C.1', () async {
    expect(
      await run(
        'aes|00112233445566778899aabbccddeeff'
        '|000102030405060708090a0b0c0d0e0f',
      ),
      startsWith('69c4e0d86a7b0430d8cdb78070b4c55a'),
    );
  });

  test('AES-128-ECB of NIST SP 800-38A F.1.1, then PKCS#7 padding', () async {
    final out = await run(
      'aes|6bc1bee22e409f96e93d7e117393172a'
      'ae2d8a571e03ac9c9eb76fac45af8e51'
      '30c81c46a35ce411e5fbc1191a0a52ef'
      'f69f2445df4f9b17ad2b417be66c3710'
      '|2b7e151628aed2a6abf7158809cf4f3c',
    );
    expect(
      out,
      startsWith(
        '3ad77bb40d7a3660a89ecaf32466ef97'
        'f5d3d58503b9699de785895a96fdbaaf'
        '43b1cd7f598ece23881b00e3ed030688'
        '7b0c785e27e8ad3f8223207104725dd4',
      ),
    );
    // 剛好整段時多補一段 16 個 0x10。
    expect(out, hasLength(160));
  });

  // 2026-12-30 音源收下、給了網址的那個請求；另外用 OpenSSL（Node 的 crypto）算過。
  test('the whole eapi form', () async {
    expect(
      await run(
        'eapi|/api/song/enhance/player/url/v1'
        '|{"ids":[139774],"level":"exhigh","encodeType":"flac"}',
      ),
      'params='
      'FA90B329E9614F79E79598F37DC2EDB487F00D1BC4C9B24CD57E6C318B907356'
      '9338432CD7D98D1A3626E997A2C53121CDC8E3282CDCC7A0AD381E663A5F2CEB'
      '02AC4DBA2598F07EFBB77FBE5C53603D485DB260FA577059C3E1CFBFB3B6E9C1'
      'AC64AB1597E1C2D54FD28846F716061311FEF73D7AECDA69A203CFAA8A4E28EB'
      'F9079749AE9ECDFBA6FED169217C91BC',
    );
  });
}
