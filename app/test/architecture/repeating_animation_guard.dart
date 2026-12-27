import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// [files]（路徑 → 原始碼）裡每個會一直重複、每個 vsync 都排一格的動畫，寫成
/// `路徑:行 寫法`。由 `repeating_animation_guard_test.dart` 執行；看 AST，不比對
/// 字串。
///
/// 抓四種寫法：
///
/// - `x.repeat()`、`x..repeat()`、`x?.repeat()`：`AnimationController` 一直重複。
/// - `addStatusListener` 裡面叫 `forward()` 或 `reverse()`：跑完就再跑，同樣
///   停不下來。
/// - `createTicker(…)` 與 `Ticker(…)`：自己排每一格。
/// - `addPersistentFrameCallback(…)`：同上。
///
/// 具名建構式（`PlayModeIconButton.repeat(…)`）與列舉值不算：前面是大寫開頭的
/// 型別名稱。
List<String> repeatingAnimations(Map<String, String> files) => [
  for (final MapEntry(key: path, value: source) in files.entries)
    ..._find(path, source),
];

List<String> _find(String path, String source) {
  final result = parseString(content: source, throwIfDiagnostics: false);
  final visitor = _Visitor();
  result.unit.accept(visitor);
  return [
    for (final (offset, what) in visitor.found)
      '$path:${result.lineInfo.getLocation(offset).lineNumber} $what',
  ];
}

class _Visitor extends RecursiveAstVisitor<void> {
  final found = <(int, String)>[];

  /// 正在 `addStatusListener` 的引數裡。
  bool _inStatusListener = false;

  static bool _isType(Expression? target) {
    final name = switch (target) {
      SimpleIdentifier(:final name) => name,
      PrefixedIdentifier(:final identifier) => identifier.name,
      _ => '',
    };
    return RegExp('^_*[A-Z]').hasMatch(name);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    final repeats =
        name == 'repeat' &&
        node.realTarget != null &&
        !_isType(node.realTarget);
    if (repeats ||
        name == 'createTicker' ||
        name == 'Ticker' ||
        name == 'addPersistentFrameCallback') {
      found.add((node.methodName.offset, '$name()'));
    } else if (_inStatusListener && (name == 'forward' || name == 'reverse')) {
      found.add((node.methodName.offset, '$name() in addStatusListener'));
    }
    final outer = _inStatusListener;
    _inStatusListener = outer || name == 'addStatusListener';
    super.visitMethodInvocation(node);
    _inStatusListener = outer;
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.type.name.lexeme == 'Ticker') {
      found.add((node.offset, 'Ticker()'));
    }
    super.visitInstanceCreationExpression(node);
  }
}
