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

/// Whether [text] plausibly references [definitionName] — a crude
/// word-boundary substring check, not real call-site resolution (that
/// would need per-language knowledge of what a "call" node looks like).
/// Used to guess at within-diff relationships: "does this other section
/// mention the thing defined here." Good enough for a suggestion that
/// only affects ordering/labeling, not for anything that needs to be
/// exactly right.
bool plausiblyReferences(String text, String definitionName) {
  final pattern = RegExp(r'\b' + RegExp.escape(definitionName) + r'\b');
  return pattern.hasMatch(text);
}
