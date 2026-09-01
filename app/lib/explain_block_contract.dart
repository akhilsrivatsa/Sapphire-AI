/// One concrete example scenario tracing a variable's value step by step,
/// e.g. "amount = '  '" -> ["starts as the raw request string", "after
/// .trim() becomes ''", "the empty check throws before reaching the
/// gateway"].
class StateTraceExample {
  final String scenario;
  final List<String> steps;

  const StateTraceExample({required this.scenario, required this.steps});
}

/// A variable-state trace for one variable, requested explicitly by name
/// -- concrete example scenarios, not an abstract description of "how it
/// changes".
class StateTrace {
  final String variableName;
  final List<StateTraceExample> examples;

  const StateTrace({required this.variableName, required this.examples});
}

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
/// lists names worth tracing further; [stateTrace] is only present when
/// the request specifically asked about one of them; [risk] is a
/// best-effort assessment -- null if the response didn't include a
/// recognizable one.
class ExplainBlockResult {
  final String explanation;
  final List<String> notableVariables;
  final CodeRisk? risk;
  final StateTrace? stateTrace;

  const ExplainBlockResult({
    required this.explanation,
    required this.notableVariables,
    this.risk,
    this.stateTrace,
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

  final rawTrace = json['stateTrace'];
  StateTrace? stateTrace;
  if (rawTrace is Map<String, dynamic>) {
    final variableName = rawTrace['variableName'];
    final rawExamples = rawTrace['examples'];
    if (variableName is String && rawExamples is List) {
      stateTrace = StateTrace(
        variableName: variableName,
        examples: rawExamples
            .whereType<Map<String, dynamic>>()
            .map(_parseExample)
            .toList(),
      );
    }
  }

  return ExplainBlockResult(
    explanation: explanation,
    notableVariables: notableVariables,
    risk: _parseRisk(json['risk']),
    stateTrace: stateTrace,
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

StateTraceExample _parseExample(Map<String, dynamic> json) {
  final scenario = json['scenario'];
  final rawSteps = json['steps'];
  return StateTraceExample(
    scenario: scenario is String ? scenario : '',
    steps: rawSteps is List ? rawSteps.whereType<String>().toList() : [],
  );
}
