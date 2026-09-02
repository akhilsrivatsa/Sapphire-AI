import 'package:diffstate/find_usage_contract.dart';
import 'package:test/test.dart';

void main() {
  group('parseUsageResult', () {
    test('parses usages and a flow summary', () {
      final result = parseUsageResult({
        'usages': [
          {
            'filePath': 'checkout.dart',
            'line': 11,
            'note': 'assigned the parsed amount',
          },
          {
            'filePath': 'checkout.dart',
            'line': 12,
            'note': 'read to compute the total',
          },
        ],
        'flowSummary': 'Parsed once, then read to build the total.',
      }, variableName: 'amount');

      expect(result.variableName, 'amount');
      expect(result.usages, hasLength(2));
      expect(result.usages.first.filePath, 'checkout.dart');
      expect(result.usages.first.line, 11);
      expect(result.usages.first.note, 'assigned the parsed amount');
      expect(
        result.flowSummary,
        'Parsed once, then read to build the total.',
      );
    });

    test('treats a missing usages list as empty rather than throwing', () {
      final result = parseUsageResult({}, variableName: 'amount');

      expect(result.usages, isEmpty);
    });

    test('treats a missing flowSummary as an empty string', () {
      final result = parseUsageResult({
        'usages': [],
      }, variableName: 'amount');

      expect(result.flowSummary, '');
    });

    test('drops a malformed usage entry instead of throwing', () {
      final result = parseUsageResult({
        'usages': [
          {'filePath': 'checkout.dart', 'line': 11, 'note': 'ok'},
          {'filePath': 'checkout.dart'}, // missing line/note
        ],
      }, variableName: 'amount');

      expect(result.usages, hasLength(1));
      expect(result.usages.first.note, 'ok');
    });
  });
}
