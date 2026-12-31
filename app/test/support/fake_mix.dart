import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:fmp/mix/mix.dart';

/// 首頁沒有隨心聽，也不挑歌：不測它的畫面用。
final List<Override> withoutMix = [
  mixProvider.overrideWith(_NoMix.new),
  mixCardProvider.overrideWith((ref, source) => const MixCard()),
];

class _NoMix extends MixController {
  @override
  MixState build() => const MixState();
  @override
  void show(String? source) {}
}
