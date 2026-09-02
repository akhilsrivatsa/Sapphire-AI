/// One usage the LLM was asked to explain, echoed back with a short note
/// on what happens to the value at that exact line.
class UsageNote {
  final String filePath;
  final int line;
  final String note;

  const UsageNote({
    required this.filePath,
    required this.line,
    required this.note,
  });
}

/// The result of asking "how is this variable actually used" -- a note per
/// real usage found, plus a short summary of how the value/state flows
/// across all of them.
class UsageResult {
  final String variableName;
  final List<UsageNote> usages;
  final String flowSummary;

  const UsageResult({
    required this.variableName,
    required this.usages,
    required this.flowSummary,
  });
}

/// Parses `find-usage`'s JSON response. Kept free of any Supabase/browser
/// import so it's unit-testable against a fixture response without a real
/// network call -- same pattern as `explain_block_contract.dart`.
UsageResult parseUsageResult(
  Map<String, dynamic> json, {
  required String variableName,
}) {
  final rawUsages = json['usages'];
  final usages = rawUsages is List
      ? rawUsages
            .whereType<Map<String, dynamic>>()
            .map(_parseNoteOrNull)
            .whereType<UsageNote>()
            .toList()
      : <UsageNote>[];

  final flowSummary = json['flowSummary'];

  return UsageResult(
    variableName: variableName,
    usages: usages,
    flowSummary: flowSummary is String ? flowSummary : '',
  );
}

UsageNote? _parseNoteOrNull(Map<String, dynamic> json) {
  final filePath = json['filePath'];
  final line = json['line'];
  final note = json['note'];
  if (filePath is! String || line is! num || note is! String) return null;
  return UsageNote(filePath: filePath, line: line.toInt(), note: note);
}
