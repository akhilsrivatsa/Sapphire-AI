import 'package:diffstate/selection_target.dart';
import 'package:test/test.dart';

void main() {
  group('looksLikeIdentifier', () {
    test('accepts a plain identifier', () {
      expect(looksLikeIdentifier('amount'), isTrue);
      expect(looksLikeIdentifier('parsedAmount'), isTrue);
      expect(looksLikeIdentifier('_privateField'), isTrue);
      expect(looksLikeIdentifier(r'$jquery'), isTrue);
      expect(looksLikeIdentifier('value123'), isTrue);
    });

    test('rejects text starting with a digit', () {
      expect(looksLikeIdentifier('123value'), isFalse);
    });

    test('rejects a whole expression or statement, not just a name', () {
      expect(looksLikeIdentifier('amount.trim()'), isFalse);
      expect(looksLikeIdentifier('final amount = 5'), isFalse);
      expect(looksLikeIdentifier('amount + 1'), isFalse);
    });

    test('rejects an empty selection', () {
      expect(looksLikeIdentifier(''), isFalse);
    });

    test('rejects a multi-line selection', () {
      expect(looksLikeIdentifier('amount\nparsedAmount'), isFalse);
    });
  });
}
