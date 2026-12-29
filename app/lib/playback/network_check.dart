import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 測試換掉它：真的會連線。
final networkCheckProvider = Provider<NetworkCheck>((ref) => NetworkCheck());

/// 分清「整個沒有網路」和「只有這個網址壞了」（決定 0155）：和音源的主機做一次
/// TLS 握手並驗憑證，不送任何 HTTP 請求。只看錯誤種類、有沒有網路介面、連不連得
/// 上 TCP 都分不出來：網路不通而開著 VPN 或在登入頁後面時，介面在、TCP 也「連得
/// 上」，憑證才騙不了人。
///
/// 只在播放連不上或正在等網路時用。
class NetworkCheck {
  NetworkCheck({this._timeout = const Duration(seconds: 3)});

  final Duration _timeout;
  Future<bool>? _checking;

  /// 連得到 [host] 嗎。同時只做一次握手，期間來問的都等同一次。
  Future<bool> reaches(String host) =>
      _checking ??= _handshake(host).whenComplete(() => _checking = null);

  Future<bool> _handshake(String host) async {
    // 和插件、轉送一樣走 dart:io 的 HttpClient，代理設定才一致。
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      // 連線（含代理與 TLS）好了才完成，這時請求還沒送出去。
      final request = await client
          .getUrl(Uri.https(host, '/'))
          .timeout(_timeout);
      request.done.ignore();
      request.abort();
      return true;
    } on Exception {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}
