/// 密鑰掃描測試用的假憑證。值照真值的長度與字元樣式在執行時接出來：寫成整段
/// 的話，測試檔自己就過不了掃描。每個值的內容都不同，片段比對才分得出是誰。
library;

final _hex = ['9f3b7c2e', '5d81a4f6', '0c6e2b9d', '7a45f1c8'].join();
final _hex2 = ['e27d9a14', '6b0f8c35', 'd4a1975e', '2c9b36f0'].join();
final _hex3 = ['41c8e5a7', 'b9326d0f', '8e5f1a2c', '3d7604b9'].join();

/// `rule` 是 `.gitleaks.toml` 的規則、`header` 是 cookie／欄位名、`constant` 是
/// 程式裡的常數名。
typedef FakeCredential = ({
  String rule,
  String header,
  String constant,
  String value,
});

final fakeCredentials = <FakeCredential>[
  (
    rule: 'bilibili-sessdata',
    header: 'SESSDATA',
    constant: 'sessdata',
    value: ['5e8d2f4a', '1790000000', 'c71b9*d3QkLmN'].join('%2C'),
  ),
  (
    rule: 'bilibili-sessdata',
    header: 'SESSDATA',
    constant: 'sessData',
    value: ['8a7b6c5d', '1791234567', 'ab12cd+efgh/ijklm=='].join(','),
  ),
  (
    rule: 'bilibili-bili-jct',
    header: 'bili_jct',
    constant: 'biliJct',
    value: _hex,
  ),
  (
    rule: 'netease-music-u',
    header: 'MUSIC_U',
    constant: 'musicU',
    value: '00$_hex2$_hex3',
  ),
  (rule: 'netease-csrf', header: '__csrf', constant: 'csrf', value: _hex2),
  (
    rule: 'google-access-token',
    header: 'token',
    constant: 'accessToken',
    value: ['ya29', 'a0Ab_Zx81-Qm4Lp7Rt2Vw9Ks3Jd6Hf0Gn5Bc'].join('.'),
  ),
  (rule: 'bilibili-upsig', header: 'upsig', constant: 'upsig', value: _hex3),
];

/// 多段帶點的 Google access token。
final dottedGoogleTokens = [
  ['ya29', 'a0Ab_Zx81-Qm4Lp7Rt2Vw9Ks3Jd6Hf0Gn5Bc', 'Uy7Ie2Ow8Pa4'].join('.'),
  ['ya29', 'c', 'b0Aaek_Tg5Yh2Uj8Ik4Ol9Pz3Xc7Vb1Nm6Qw0Er5Ty2Ui8'].join('.'),
];

/// [printed] 裡出現的 [secrets] 片段（連續 6 個字元）。
List<String> leakedFragments(String printed, Iterable<String> secrets) => [
  for (final secret in secrets)
    for (var i = 0; i + 6 <= secret.length; i++)
      if (printed.contains(secret.substring(i, i + 6)))
        secret.substring(i, i + 6),
];
