import 'package:diffstate/dry_run_contract.dart';
import 'package:test/test.dart';

void main() {
  group('parseDryRunResult', () {
    test('parses inputs and steps', () {
      final result = parseDryRunResult({
        'inputs': [
          {'name': 'amount', 'value': "'12.50'"},
        ],
        'steps': [
          {
            'line': 11,
            'note': 'parses the raw string into a number',
            'variables': [
              {'name': 'amount', 'value': '12.5'},
            ],
          },
          {
            'line': 12,
            'note': 'total is derived from amount',
            'variables': [
              {'name': 'amount', 'value': '12.5'},
              {'name': 'total', 'value': '13.5'},
            ],
          },
        ],
      });

      expect(result.inputs, hasLength(1));
      expect(result.inputs.first.name, 'amount');
      expect(result.inputs.first.value, "'12.50'");
      expect(result.steps, hasLength(2));
      expect(result.steps[0].line, 11);
      expect(result.steps[0].variables, hasLength(1));
      expect(result.steps[1].variables, hasLength(2));
      expect(result.steps[1].variables[1].name, 'total');
    });

    test('treats missing inputs/steps as empty rather than throwing', () {
      final result = parseDryRunResult({});

      expect(result.inputs, isEmpty);
      expect(result.steps, isEmpty);
    });

    test('drops a malformed step instead of throwing', () {
      final result = parseDryRunResult({
        'steps': [
          {'line': 11, 'note': 'ok', 'variables': []},
          {'note': 'missing a line number'},
        ],
      });

      expect(result.steps, hasLength(1));
      expect(result.steps.first.note, 'ok');
    });

    test('treats a missing variables list on a step as empty', () {
      final result = parseDryRunResult({
        'steps': [
          {'line': 11, 'note': 'ok'},
        ],
      });

      expect(result.steps.first.variables, isEmpty);
    });

    test('drops a malformed variable entry instead of throwing', () {
      final result = parseDryRunResult({
        'steps': [
          {
            'line': 11,
            'note': 'ok',
            'variables': [
              {'name': 'amount', 'value': '12.5'},
              {'name': 'total'}, // missing value
            ],
          },
        ],
      });

      expect(result.steps.first.variables, hasLength(1));
      expect(result.steps.first.variables.first.name, 'amount');
    });
  });
}
