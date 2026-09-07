import 'package:diffstate/narrate_pr_contract.dart';
import 'package:test/test.dart';

void main() {
  group('parseNarratePrResult', () {
    test('parses the hook, summary, entry point, features, and references in order', () {
      final result = parseNarratePrResult({
        'hook': 'You asked for: "add an LRU cache to the API client."',
        'overallSummary': 'Adds a bounded LRU cache in front of API calls.',
        'entryPointSectionId': 'sec-1',
        'features': [
          {
            'id': 'cache',
            'title': 'The LRU cache itself',
            'before': 'No caching existed.',
            'after': 'A bounded LRU cache wraps repeated lookups.',
            'why': 'Avoids redundant API calls.',
            'sectionIds': ['sec-1'],
            'risk': 'medium',
          },
          {
            'id': 'wiring',
            'title': 'Wiring the cache in',
            'before': 'The client called the API directly.',
            'after': 'The client checks the cache first.',
            'why': 'Actually uses the new cache.',
            'sectionIds': ['sec-2', 'sec-3'],
            'risk': 'low',
          },
        ],
        'references': [
          {
            'fromFeatureId': 'wiring',
            'toFeatureId': 'cache',
            'viaSymbol': 'LruCache',
            'reason': 'Constructs the cache added above.',
          },
        ],
      });

      expect(
        result.hook,
        'You asked for: "add an LRU cache to the API client."',
      );
      expect(
        result.overallSummary,
        'Adds a bounded LRU cache in front of API calls.',
      );
      expect(result.entryPointSectionId, 'sec-1');
      expect(result.features, hasLength(2));

      final cache = result.features[0];
      expect(cache.id, 'cache');
      expect(cache.risk, FeatureRisk.medium);
      expect(cache.sectionIds, ['sec-1']);

      final wiring = result.features[1];
      expect(wiring.sectionIds, ['sec-2', 'sec-3']);
      expect(wiring.risk, FeatureRisk.low);

      expect(result.references, hasLength(1));
      final reference = result.references.single;
      expect(reference.fromFeatureId, 'wiring');
      expect(reference.toFeatureId, 'cache');
      expect(reference.viaSymbol, 'LruCache');
      // Never trusted from the model -- always starts unconfirmed until
      // confirmNarrateReferences verifies it for real.
      expect(reference.confirmed, isFalse);
    });

    test('treats missing hook/summary/entryPoint as empty/null', () {
      final result = parseNarratePrResult({'features': []});

      expect(result.hook, '');
      expect(result.overallSummary, '');
      expect(result.entryPointSectionId, isNull);
    });

    test('treats missing features/references lists as empty', () {
      final result = parseNarratePrResult({});

      expect(result.features, isEmpty);
      expect(result.references, isEmpty);
    });

    test('drops a malformed feature instead of throwing', () {
      final result = parseNarratePrResult({
        'features': [
          {
            'id': 'ok',
            'title': 'ok',
            'before': 'ok',
            'after': 'ok',
            'why': 'ok',
            'sectionIds': ['sec-1'],
          },
          {'title': 'missing id'},
        ],
      });

      expect(result.features, hasLength(1));
      expect(result.features.first.id, 'ok');
    });

    test('treats a missing sectionIds list as empty', () {
      final result = parseNarratePrResult({
        'features': [
          {'id': 'ok', 'title': 'ok'},
        ],
      });

      expect(result.features.first.sectionIds, isEmpty);
    });

    test('ignores a risk with an unrecognized level instead of throwing', () {
      final result = parseNarratePrResult({
        'features': [
          {'id': 'ok', 'title': 'ok', 'risk': 'catastrophic'},
        ],
      });

      expect(result.features.first.risk, isNull);
    });

    test('drops a malformed reference instead of throwing', () {
      final result = parseNarratePrResult({
        'references': [
          {'fromFeatureId': 'a', 'toFeatureId': 'b', 'viaSymbol': 'thing'},
          {'reason': 'missing fromFeatureId, toFeatureId, and viaSymbol'},
        ],
      });

      expect(result.references, hasLength(1));
      expect(result.references.single.viaSymbol, 'thing');
    });
  });
}
