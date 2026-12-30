import 'dart:math' as math;

/// 清單裡選取了哪幾列，桌面清單的慣例：⌘ 點一下加減一列、⇧ 點一下選一段、
/// ↑／↓ 只選一列。[anchor] 是最後點到的那列：⇧ 從它開始，鍵盤焦點也在它。
class RowSelection<K extends Object> {
  final Set<K> _keys = {};
  K? _anchor;

  K? get anchor => _anchor;
  int get length => _keys.length;
  bool get isEmpty => _keys.isEmpty;

  bool contains(K key) => _keys.contains(key);

  /// 用滑鼠點 [key]。[order] 是畫面上由上到下的所有列。
  void click(
    K key,
    List<K> order, {
    required bool toggle,
    required bool range,
  }) {
    final from = _anchor == null ? -1 : order.indexOf(_anchor!);
    final to = order.indexOf(key);
    if (range && from >= 0 && to >= 0) {
      _keys
        ..clear()
        ..addAll(order.sublist(math.min(from, to), math.max(from, to) + 1));
    } else if (toggle) {
      if (!_keys.remove(key)) _keys.add(key);
      _anchor = key;
    } else {
      only(key);
    }
  }

  void only(K key) {
    _keys
      ..clear()
      ..add(key);
    _anchor = key;
  }

  /// 只移焦點，不動選了哪幾列。
  void moveAnchor(K key) => _anchor = key;

  void clear() {
    _keys.clear();
    _anchor = null;
  }

  /// 清單換了：不在 [order] 裡的不再算選取。
  void retain(Iterable<K> order) {
    final there = order is Set<K> ? order : order.toSet();
    _keys.retainAll(there);
    if (!there.contains(_anchor)) _anchor = null;
  }
}
