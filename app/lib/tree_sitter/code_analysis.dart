import 'syntax_node.dart';

/// A named thing declared in a file — a function, class, or variable —
/// found by walking its syntax tree. Used both to classify what a
/// section touches and to guess at within-diff relationships.
class CodeDefinition {
  final String name;
  final String kind; // 'function' | 'class' | 'variable'
  final int startLine;
  final int endLine;

  CodeDefinition({
    required this.name,
    required this.kind,
    required this.startLine,
    required this.endLine,
  });
}

/// Node-type substrings that indicate what kind of thing a node
/// represents. Deliberately a loose heuristic, not an exact per-language
/// mapping table — tree-sitter grammars tend to name these kinds of
/// nodes fairly consistently across languages (e.g. "function_declaration",
/// "function_definition", "method_definition" all contain "function" or
/// "method"), and this only needs to be right often enough to be a useful
/// filter/suggestion, not perfectly correct — see DESIGN.md phase 9:
/// ~80% accuracy is an accepted tradeoff here, since none of this ever
/// hides content, only labels or orders it.
const _kindByTypeSubstring = {
  'function': 'function',
  'method': 'function',
  'class': 'class',
  'variable': 'variable',
  'assignment': 'variable',
};

/// Walks a parsed file and finds every function/class/variable
/// declaration that has a name.
List<CodeDefinition> findDefinitions(SyntaxNode root) {
  final definitions = <CodeDefinition>[];
  for (final node in root.walk()) {
    final kind = _kindOf(node.type);
    if (kind == null) continue;
    final name = _nameOf(node);
    if (name == null) continue;
    definitions.add(
      CodeDefinition(
        name: name,
        kind: kind,
        startLine: node.startLine,
        endLine: node.endLine,
      ),
    );
  }
  return definitions;
}

String? _kindOf(String nodeType) {
  for (final entry in _kindByTypeSubstring.entries) {
    if (nodeType.contains(entry.key)) return entry.value;
  }
  return null;
}

/// The name of a declaration node — the first "identifier"-like child,
/// which is where most grammars put a declaration's own name (as opposed
/// to its parameters, body, etc.).
String? _nameOf(SyntaxNode node) {
  for (final child in node.children) {
    if (child.type.contains('identifier')) return child.text;
  }
  return null;
}

/// The innermost definition whose line range contains [line], if any —
/// used to classify a diff section by what it's inside. Prefers the
/// smallest enclosing range, so a variable inside a function reports as
/// the variable, not the whole surrounding function.
CodeDefinition? enclosingDefinition(
  List<CodeDefinition> definitions,
  int line,
) {
  CodeDefinition? best;
  for (final def in definitions) {
    if (line < def.startLine || line > def.endLine) continue;
    if (best == null ||
        (def.endLine - def.startLine) < (best.endLine - best.startLine)) {
      best = def;
    }
  }
  return best;
}

/// One real place in the code where a name is used, as opposed to
/// defined — found inside an actual call/invocation expression, not
/// just anywhere the name's text happens to appear (a comment, a string,
/// an unrelated identifier that shares a substring).
class CodeReference {
  final String name;
  final int line;

  CodeReference({required this.name, required this.line});
}

/// Finds every name used inside a real call or invocation expression —
/// both whatever's being called and whatever's passed to it. Used to
/// link a diff section that changes a definition to another section
/// that actually calls it or passes it somewhere, using the file's real
/// parsed structure instead of guessing from raw diff text (which only
/// has the changed lines and a few lines of context, and can't tell "the
/// name's text appears here" apart from "this code actually uses the
/// thing").
///
/// Loosely scoped by node-type substring ("call", "invocation"), same
/// reasoning as [_kindByTypeSubstring] — not exact per-language node
/// knowledge, just consistent enough across grammars to be useful. Can
/// double-count a name in nested calls (`foo(bar())` walks `bar`'s
/// identifier as part of both the inner and outer call) — harmless here,
/// since results only ever feed a set of related section ids.
List<CodeReference> findCallReferences(SyntaxNode root) {
  final references = <CodeReference>[];
  for (final node in root.walk()) {
    if (!node.type.contains('call') && !node.type.contains('invocation')) continue;
    for (final descendant in node.walk()) {
      if (descendant.type.contains('identifier')) {
        references.add(CodeReference(name: descendant.text, line: descendant.startLine));
      }
    }
  }
  return references;
}
