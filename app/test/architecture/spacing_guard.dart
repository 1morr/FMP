import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// [files]（路徑 → 原始碼）裡直接寫數字的間距，寫成 `路徑:行 寫法`。間距只用
/// `FmpSpace`（根目錄 `DESIGN.md` 第 4 節）。由 `spacing_guard_test.dart` 執行。
///
/// 算間距的：`EdgeInsets…(…)` 的引數、沒有 child 的 `SizedBox(width/height)`、
/// `spacing:`、`runSpacing:`。0 不算；乘除的倍數（`(a - b) / 2`、`2 * x`）不算。
/// 先存進常數再用的抓不到。
List<String> literalSpacing(Map<String, String> files) => [
  for (final MapEntry(key: path, value: source) in files.entries)
    ..._find(path, source),
];

List<String> _find(String path, String source) {
  final result = parseString(content: source, throwIfDiagnostics: false);
  final visitor = _Visitor();
  result.unit.accept(visitor);
  return [
    for (final node in visitor.found)
      '$path:${result.lineInfo.getLocation(node.offset).lineNumber} $node',
  ];
}

class _Visitor extends RecursiveAstVisitor<void> {
  final found = <AstNode>[];

  void _check(String name, ArgumentList arguments) {
    if (name.startsWith('EdgeInsets')) {
      arguments.accept(_Literals(found));
      return;
    }
    final named = {
      for (final a in arguments.arguments)
        if (a is NamedArgument) a.name.lexeme: a.argumentExpression,
    };
    if (name.split('.').first == 'SizedBox' && !named.containsKey('child')) {
      named['width']?.accept(_Literals(found));
      named['height']?.accept(_Literals(found));
    }
    named['spacing']?.accept(_Literals(found));
    named['runSpacing']?.accept(_Literals(found));
  }

  /// 沒解析型別時，沒寫 `const` 的建構式看起來是呼叫。
  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.target;
    _check(
      target == null ? node.methodName.name : '$target.${node.methodName}',
      node.argumentList,
    );
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _check('${node.constructorName}', node.argumentList);
    super.visitInstanceCreationExpression(node);
  }
}

class _Literals extends RecursiveAstVisitor<void> {
  _Literals(this.found);

  final List<AstNode> found;

  void _add(Literal node, num? value) {
    final parent = node.parent;
    final factor =
        parent is BinaryExpression &&
        (parent.operator.lexeme == '*' || parent.operator.lexeme == '/');
    if (value != 0 && !factor) found.add(node);
  }

  @override
  void visitIntegerLiteral(IntegerLiteral node) => _add(node, node.value);

  @override
  void visitDoubleLiteral(DoubleLiteral node) => _add(node, node.value);
}
