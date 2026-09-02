import 'package:diffstate/models.dart';
import 'package:diffstate/usage_search.dart';
import 'package:test/test.dart';

Section _section(String id, String filePath, int startLine) => Section(
  id: id,
  filePath: filePath,
  startLine: startLine,
  endLine: startLine,
  isSimple: false,
);

void main() {
  group('findUsages', () {
    test('finds a whole-word match and reports its real line number', () {
      final matches = findUsages(
        variableName: 'amount',
        sections: [_section('s1', 'checkout.dart', 10)],
        diffTextBySectionId: {
          's1': '@@ -10,3 +10,3 @@\n'
              ' final amount = parse(raw);\n'
              ' final total = amount + fee;\n'
              ' return total;',
        },
      );

      expect(matches, hasLength(2));
      expect(matches[0].filePath, 'checkout.dart');
      expect(matches[0].line, 10);
      expect(matches[0].snippet, 'final amount = parse(raw);');
      expect(matches[1].line, 11);
    });

    test('rejects a substring match that is not a whole word', () {
      final matches = findUsages(
        variableName: 'amount',
        sections: [_section('s1', 'checkout.dart', 10)],
        diffTextBySectionId: {
          's1': '@@ -10,1 +10,1 @@\n final totalamounts = 0;',
        },
      );

      expect(matches, isEmpty);
    });

    test('skips removed lines, which no longer exist in the current file', () {
      final matches = findUsages(
        variableName: 'amount',
        sections: [_section('s1', 'checkout.dart', 10)],
        diffTextBySectionId: {
          's1': '@@ -10,2 +10,1 @@\n'
              '-final amount = oldParse(raw);\n'
              '+final total = 0;',
        },
      );

      expect(matches, isEmpty);
    });

    test('searches across every section in every file', () {
      final matches = findUsages(
        variableName: 'amount',
        sections: [
          _section('s1', 'checkout.dart', 10),
          _section('s2', 'invoice.dart', 4),
        ],
        diffTextBySectionId: {
          's1': '@@ -10,1 +10,1 @@\n final amount = 5;',
          's2': '@@ -4,1 +4,1 @@\n final amount = 9;',
        },
      );

      expect(matches.map((m) => m.filePath), ['checkout.dart', 'invoice.dart']);
    });

    test('caps results at maxResults', () {
      final lines = List.generate(5, (i) => ' final amount$i = amount;').join(
        '\n',
      );
      final matches = findUsages(
        variableName: 'amount',
        sections: [_section('s1', 'checkout.dart', 1)],
        diffTextBySectionId: {'s1': '@@ -1,5 +1,5 @@\n$lines'},
        maxResults: 3,
      );

      expect(matches, hasLength(3));
    });

    test('skips a section with no diff text recorded for it', () {
      final matches = findUsages(
        variableName: 'amount',
        sections: [_section('s1', 'checkout.dart', 10)],
        diffTextBySectionId: {},
      );

      expect(matches, isEmpty);
    });
  });
}
