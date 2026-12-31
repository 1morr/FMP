import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/settings_store.dart';

/// 首頁只看哪個音源（插件 id），null 是全部（決定 0170）。重開還在；那個插件不在
/// 了就當成全部。
final homeSourceProvider = NotifierProvider<HomeSource, String?>(
  HomeSource.new,
);

class HomeSource extends SavedSetting<String?> {
  @override
  String get key => 'home.source';

  @override
  String? get fallback => null;

  @override
  ({String? value})? decode(String raw) => (value: raw.isEmpty ? null : raw);

  @override
  String encode(String? value) => value ?? '';
}
