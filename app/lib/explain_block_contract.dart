/// How risky/complicated a selected block is to reason about -- a
/// judgment call made on demand, alongside the explanation, not a
/// background scan that flags things unprompted.
enum RiskLevel { low, medium, high }

/// A risk assessment for one selected block: how risky it is, and a
/// concrete reason why -- not just a bare label.
class CodeRisk {
  final RiskLevel level;
  final String reason;

  const CodeRisk({required this.level, required this.reason});
}

/// The result of asking to explain one selected block. [notableVariables]
/// lists names worth digging into further with the separate "show usage"
/// action; [risk] is a best-effort assessment -- null if the response
/// didn't include a recognizable one.
class ExplainBlockResult {
  final String explanation;
  final List<String> notableVariables;
  final CodeRisk? risk;

  const ExplainBlockResult({
    required this.explanation,
    required this.notableVariables,
    this.risk,
  });
}

/// Parses `explain-block`'s JSON response. Kept free of any
/// Supabase/browser import so it's unit-testable against a fixture
/// response without a real network call -- same pattern as
/// `code_classification_contract.dart` and `pull_request_feed_contract.dart`.
ExplainBlockResult parseExplainBlockResult(Map<String, dynamic> json) {
  final explanation = json['explanation'];
  if (explanation is! String) {
    throw const FormatException('Expected a string "explanation".');
  }

  final rawNotable = json['notableVariables'];
  final notableVariables = rawNotable is List
      ? rawNotable.whereType<String>().toList()
      : <String>[];

  return ExplainBlockResult(
    explanation: explanation,
    notableVariables: notableVariables,
    risk: _parseRisk(json['risk']),
  );
}

CodeRisk? _parseRisk(dynamic json) {
  if (json is! Map<String, dynamic>) return null;
  final level = switch (json['level']) {
    'low' => RiskLevel.low,
    'medium' => RiskLevel.medium,
    'high' => RiskLevel.high,
    _ => null,
  };
  final reason = json['reason'];
  if (level == null || reason is! String) return null;
  return CodeRisk(level: level, reason: reason);
}
