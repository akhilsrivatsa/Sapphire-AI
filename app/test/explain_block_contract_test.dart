import 'package:diffstate/explain_block_contract.dart';
import 'package:test/test.dart';

void main() {
  group('parseExplainBlockResult', () {
    test('parses a plain explanation with no state trace requested', () {
      final result = parseExplainBlockResult({
        'explanation': 'Validates the amount before charging the gateway.',
        'notableVariables': ['amount', 'parsedAmount'],
      });

      expect(
        result.explanation,
        'Validates the amount before charging the gateway.',
      );
      expect(result.notableVariables, ['amount', 'parsedAmount']);
      expect(result.stateTrace, isNull);
    });

    test('parses a state trace with multiple example scenarios', () {
      final result = parseExplainBlockResult({
        'explanation': 'Parses and validates the amount.',
        'notableVariables': ['amount'],
        'stateTrace': {
          'variableName': 'amount',
          'examples': [
            {
              'scenario': "amount = '  '",
              'steps': [
                'starts as the raw request string',
                "after trim() becomes ''",
                'the empty check throws before reaching the gateway',
              ],
            },
            {
              'scenario': "amount = '12.50'",
              'steps': ['parses to Money(12.50)', 'passed to the gateway'],
            },
          ],
        },
      });

      expect(result.stateTrace, isNotNull);
      expect(result.stateTrace!.variableName, 'amount');
      expect(result.stateTrace!.examples, hasLength(2));
      expect(result.stateTrace!.examples.first.scenario, "amount = '  '");
      expect(result.stateTrace!.examples.first.steps, hasLength(3));
    });

    test('treats a missing notableVariables list as empty rather than throwing', () {
      final result = parseExplainBlockResult({
        'explanation': 'A short explanation.',
      });

      expect(result.notableVariables, isEmpty);
    });

    test('throws when explanation is missing', () {
      expect(
        () => parseExplainBlockResult({'notableVariables': []}),
        throwsFormatException,
      );
    });

    test('ignores a malformed stateTrace instead of throwing', () {
      final result = parseExplainBlockResult({
        'explanation': 'A short explanation.',
        'notableVariables': [],
        'stateTrace': {'variableName': 'amount'}, // missing examples
      });

      expect(result.stateTrace, isNull);
    });
  });
}
