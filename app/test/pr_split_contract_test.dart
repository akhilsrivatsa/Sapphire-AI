import 'package:diffstate/pr_split_contract.dart';
import 'package:test/test.dart';

void main() {
  group('parseSplitPrResult', () {
    test('parses the overall summary and groups in order', () {
      final result = parseSplitPrResult({
        'overallSummary': 'Adds rate limiting to the checkout API.',
        'groups': [
          {
            'title': 'Rate limiter',
            'summary': 'Adds the new token-bucket rate limiter.',
            'filePaths': ['lib/rate_limiter.dart'],
          },
          {
            'title': 'Tests',
            'summary': 'Covers the rate limiter above.',
            'filePaths': ['test/rate_limiter_test.dart'],
          },
        ],
      });

      expect(
        result.overallSummary,
        'Adds rate limiting to the checkout API.',
      );
      expect(result.groups, hasLength(2));
      expect(result.groups[0].title, 'Rate limiter');
      expect(result.groups[0].filePaths, ['lib/rate_limiter.dart']);
      expect(result.groups[1].title, 'Tests');
    });

    test('treats a missing overallSummary as an empty string', () {
      final result = parseSplitPrResult({'groups': []});

      expect(result.overallSummary, '');
    });

    test('treats a missing groups list as empty rather than throwing', () {
      final result = parseSplitPrResult({});

      expect(result.groups, isEmpty);
    });

    test('drops a malformed group instead of throwing', () {
      final result = parseSplitPrResult({
        'groups': [
          {
            'title': 'ok',
            'summary': 'ok',
            'filePaths': ['a.dart'],
          },
          {'title': 'missing summary'},
        ],
      });

      expect(result.groups, hasLength(1));
      expect(result.groups.first.title, 'ok');
    });

    test('treats a missing filePaths list on a group as empty', () {
      final result = parseSplitPrResult({
        'groups': [
          {'title': 'ok', 'summary': 'ok'},
        ],
      });

      expect(result.groups.first.filePaths, isEmpty);
    });
  });
}
