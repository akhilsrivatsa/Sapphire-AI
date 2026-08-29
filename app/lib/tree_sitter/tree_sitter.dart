import 'dart:js_interop';
import 'tree_sitter_interop.dart';

/// One node in a parsed syntax tree, in plain Dart — nothing from this
/// point on (outside this file) needs to touch JS interop types directly.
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

SyntaxNode _convert(JSNode node) {
  final jsChildren = node.namedChildren.toDart;
  return SyntaxNode(
    type: node.type,
    text: node.text,
    startLine: node.startPosition.row,
    endLine: node.endPosition.row,
    children: jsChildren.map(_convert).toList(),
  );
}

/// One loaded grammar, ready to parse source text in whatever language it
/// was built for.
class TreeSitterLanguage {
  final JSLanguage _jsLanguage;
  TreeSitterLanguage._(this._jsLanguage);

  static final Map<String, Future<TreeSitterLanguage>> _cache = {};

  /// Loads a language's grammar from a WASM file URL. Cached by URL, so
  /// loading the same language twice (e.g. across multiple files in one
  /// PR) only fetches and compiles the WASM once.
  static Future<TreeSitterLanguage> load(String wasmUrl) {
    return _cache.putIfAbsent(wasmUrl, () async {
      await treeSitterReadyPromise.toDart;
      final jsLanguage = await JSLanguage.load(wasmUrl).toDart as JSLanguage;
      return TreeSitterLanguage._(jsLanguage);
    });
  }

  /// Parses source text into a plain-Dart syntax tree, rooted at this
  /// return value. Returns null if parsing genuinely couldn't happen
  /// (e.g. no language assigned — shouldn't occur through this API, but
  /// matches what the underlying library can return).
  SyntaxNode? parse(String sourceText) {
    final parser = JSParser()..setLanguage(_jsLanguage);
    final tree = parser.parse(sourceText);
    if (tree == null) return null;
    return _convert(tree.rootNode);
  }
}
