import 'diff.dart';
import 'models.dart';

/// One real line, anywhere across the PR's changed files, where a searched
/// name appears as a whole word.
class UsageMatch {
  final String filePath;
  final int line;
  final String snippet;

  const UsageMatch({
    required this.filePath,
    required this.line,
    required this.snippet,
  });
}

/// Finds every real (rendered, non-removed) diff line across [sections]
/// where [variableName] appears as a whole word -- a plain, deterministic
/// text search, not an LLM call, so it's instant and always grounded in
/// real code. Matches are capped at [maxResults] so a very common short
/// name (e.g. "data") can't blow past the LLM budget the results are later
/// sent to.
///
/// Every match is a line the rendered diff actually carries a `data-line`
/// element for (see `numberedRealDiffLines`), so a caller can always
/// scroll to and highlight whatever this returns.
List<UsageMatch> findUsages({
  required String variableName,
  required List<Section> sections,
  required Map<String, String> diffTextBySectionId,
  int maxResults = 20,
}) {
  final pattern = RegExp(r'\b' + RegExp.escape(variableName) + r'\b');
  final matches = <UsageMatch>[];

  for (final section in sections) {
    if (matches.length >= maxResults) break;
    final diffText = diffTextBySectionId[section.id];
    if (diffText == null) continue;

    for (final line in numberedRealDiffLines(diffText, section.startLine)) {
      if (matches.length >= maxResults) break;
      if (!pattern.hasMatch(line.text)) continue;
      matches.add(
        UsageMatch(
          filePath: section.filePath,
          line: line.line,
          snippet: line.text.trim(),
        ),
      );
    }
  }

  return matches;
}
