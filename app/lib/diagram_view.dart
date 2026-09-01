import 'models.dart';

/// Builds a Mermaid flowchart definition for one section and the other
/// sections it plausibly relates to -- reusing the exact same
/// relationship data already computed for the "may relate to" links
/// (see `code_classification_contract.dart`), not a new LLM call. This
/// is structural fact already computed and trusted; asking a model to
/// invent diagram structure separately would risk it disagreeing with
/// what "may relate to" already says, for no real benefit.
///
/// Undirected on purpose: [Section.relatedSectionIds] doesn't track
/// which side defines and which side calls, matching the existing "may
/// relate to" wording ("a guess to help pick review order, not a
/// guarantee") -- this draws plain connecting lines, not arrows implying
/// a direction we don't actually know.
///
/// Returns null when there's nothing to diagram (no related sections).
String? buildRelationshipDiagram(Section center, List<Section> related) {
  if (related.isEmpty) return null;

  final buffer = StringBuffer('flowchart LR\n');
  buffer.writeln(
    '  classDef centerNode fill:#5b4bc4,color:#ffffff,stroke:#5b4bc4;',
  );
  buffer.writeln('  n0["${_diagramLabel(center)}"]');
  buffer.writeln('  class n0 centerNode');
  for (var i = 0; i < related.length; i++) {
    final nodeId = 'n${i + 1}';
    buffer.writeln('  $nodeId["${_diagramLabel(related[i])}"]');
    buffer.writeln('  n0 --- $nodeId');
  }
  return buffer.toString();
}

/// A short, safe-for-Mermaid label for a section -- its file's basename
/// plus the line it starts at, with characters that would break Mermaid
/// node syntax (quotes, brackets) replaced rather than escaped, since
/// Mermaid's own escaping rules are stricter than a display label needs
/// to bother with.
String _diagramLabel(Section section) {
  final name = _basename(section.filePath)
      .replaceAll('"', "'")
      .replaceAll('[', '(')
      .replaceAll(']', ')');
  return '$name:${section.startLine}';
}

String _basename(String filePath) {
  final slash = filePath.lastIndexOf('/');
  return slash == -1 ? filePath : filePath.substring(slash + 1);
}
