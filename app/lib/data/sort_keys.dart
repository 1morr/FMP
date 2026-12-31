/// 歌單與曲目的順序存成整數鍵，相鄰隔 [sortKeyStep]：搬動時取前後兩個的中間，只寫
/// 搬的那幾列。
const sortKeyStep = 1 << 20;

/// 放在 [before] 後面、[after] 前面的 [count] 個鍵，由小到大。[before] 是 null 是放
/// 最前面，[after] 是 null 是放最後面。中間塞不下時是 null，要整張重新編號。
List<int>? sortKeysBetween(int? before, int? after, int count) {
  if (before == null || after == null) {
    final first = switch ((before, after)) {
      (final before?, _) => before + sortKeyStep,
      (_, final after?) => after - sortKeyStep * count,
      _ => 0,
    };
    return [for (var i = 0; i < count; i++) first + sortKeyStep * i];
  }
  final step = (after - before) ~/ (count + 1);
  if (step < 1) return null;
  return [for (var i = 1; i <= count; i++) before + step * i];
}
