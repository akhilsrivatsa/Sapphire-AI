/// One sample input value the simulation actually used -- either typed by
/// the reviewer or invented by the model, echoed back either way so the UI
/// can show exactly what was simulated.
class DryRunInput {
  final String name;
  final String value;

  const DryRunInput({required this.name, required this.value});
}

/// A variable's value at one step of a simulated run.
class DryRunVariable {
  final String name;
  final String value;

  const DryRunVariable({required this.name, required this.value});
}

/// One step of a simulated run: a real line number, a short note on what
/// happens there, and every variable relevant at that point.
class DryRunStep {
  final int line;
  final String note;
  final List<DryRunVariable> variables;

  const DryRunStep({
    required this.line,
    required this.note,
    required this.variables,
  });
}

/// The result of simulating one selected block against sample inputs --
/// explicitly a simulation, not a record of real code execution.
class DryRunResult {
  final List<DryRunInput> inputs;
  final List<DryRunStep> steps;

  const DryRunResult({required this.inputs, required this.steps});
}

/// Parses `dry-run-trace`'s JSON response. Kept free of any
/// Supabase/browser import so it's unit-testable against a fixture
/// response without a real network call -- same pattern as
/// `explain_block_contract.dart` and `find_usage_contract.dart`.
DryRunResult parseDryRunResult(Map<String, dynamic> json) {
  final rawInputs = json['inputs'];
  final inputs = rawInputs is List
      ? rawInputs
            .whereType<Map<String, dynamic>>()
            .map(_parseInputOrNull)
            .whereType<DryRunInput>()
            .toList()
      : <DryRunInput>[];

  final rawSteps = json['steps'];
  final steps = rawSteps is List
      ? rawSteps
            .whereType<Map<String, dynamic>>()
            .map(_parseStepOrNull)
            .whereType<DryRunStep>()
            .toList()
      : <DryRunStep>[];

  return DryRunResult(inputs: inputs, steps: steps);
}

DryRunInput? _parseInputOrNull(Map<String, dynamic> json) {
  final name = json['name'];
  final value = json['value'];
  if (name is! String || value is! String) return null;
  return DryRunInput(name: name, value: value);
}

DryRunStep? _parseStepOrNull(Map<String, dynamic> json) {
  final line = json['line'];
  final note = json['note'];
  if (line is! num || note is! String) return null;

  final rawVariables = json['variables'];
  final variables = rawVariables is List
      ? rawVariables
            .whereType<Map<String, dynamic>>()
            .map(_parseVariableOrNull)
            .whereType<DryRunVariable>()
            .toList()
      : <DryRunVariable>[];

  return DryRunStep(line: line.toInt(), note: note, variables: variables);
}

DryRunVariable? _parseVariableOrNull(Map<String, dynamic> json) {
  final name = json['name'];
  final value = json['value'];
  if (name is! String || value is! String) return null;
  return DryRunVariable(name: name, value: value);
}
