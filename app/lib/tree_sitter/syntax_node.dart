/// One node in a parsed syntax tree, in plain Dart — nothing outside
/// `tree_sitter.dart` itself needs to touch the underlying JS library
/// directly. Kept in its own file (no imports) so the classification logic
/// in `code_analysis.dart` can be unit-tested on the Dart VM, without
/// pulling in the browser-only JS interop that parsing a real file needs.
class SyntaxNode {
  /// The grammar rule this node matches, e.g. "function_declaration",
  /// "identifier", "call_expression". What these are called depends on
  /// the language's grammar.
  final String type;

  /// The exact source text this node spans.
  final String text;

  /// Zero-based line numbers this node spans in the source it was parsed
  /// from.
  final int startLine;
  final int endLine;

  final List<SyntaxNode> children;

  SyntaxNode({
    required this.type,
    required this.text,
    required this.startLine,
    required this.endLine,
    required this.children,
  });

  /// Walks this node and every node beneath it, depth-first.
  Iterable<SyntaxNode> walk() sync* {
    yield this;
    for (final child in children) {
      yield* child.walk();
    }
  }
}
