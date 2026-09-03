/// One proposed group from splitting a PR -- purely an internal
/// SapphireAI concept, never a real GitHub pull request.
class PrSplitGroup {
  final String title;
  final String summary;
  final List<String> filePaths;

  const PrSplitGroup({
    required this.title,
    required this.summary,
    required this.filePaths,
  });
}

/// The full proposed split for one PR: a whole-PR summary, plus an
/// ordered list of groups meant to be reviewed in that order.
class PrSplitResult {
  final String overallSummary;
  final List<PrSplitGroup> groups;

  const PrSplitResult({required this.overallSummary, required this.groups});
}

/// Parses `split-pr`'s JSON response. Kept free of any Supabase/browser
/// import so it's unit-testable against a fixture response without a
/// real network call -- same pattern as `find_usage_contract.dart` and
/// `dry_run_contract.dart`.
PrSplitResult parseSplitPrResult(Map<String, dynamic> json) {
  final overallSummary = json['overallSummary'];

  final rawGroups = json['groups'];
  final groups = rawGroups is List
      ? rawGroups
            .whereType<Map<String, dynamic>>()
            .map(_parseGroupOrNull)
            .whereType<PrSplitGroup>()
            .toList()
      : <PrSplitGroup>[];

  return PrSplitResult(
    overallSummary: overallSummary is String ? overallSummary : '',
    groups: groups,
  );
}

PrSplitGroup? _parseGroupOrNull(Map<String, dynamic> json) {
  final title = json['title'];
  final summary = json['summary'];
  if (title is! String || summary is! String) return null;

  final rawFilePaths = json['filePaths'];
  final filePaths = rawFilePaths is List
      ? rawFilePaths.whereType<String>().toList()
      : <String>[];

  return PrSplitGroup(title: title, summary: summary, filePaths: filePaths);
}
