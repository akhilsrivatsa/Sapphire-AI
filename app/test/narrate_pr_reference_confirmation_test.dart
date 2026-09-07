import 'package:diffstate/models.dart';
import 'package:diffstate/narrate_pr_contract.dart';
import 'package:test/test.dart';

void main() {
  group('confirmNarrateReferences', () {
    final cacheSection = Section(
      id: 'sec-1',
      filePath: 'lib/cache.dart',
      startLine: 1,
      endLine: 5,
      isSimple: false,
    );
    final wiringSection = Section(
      id: 'sec-2',
      filePath: 'lib/client.dart',
      startLine: 10,
      endLine: 14,
      isSimple: false,
    );

    NarratePrResult resultWith(String viaSymbol) => NarratePrResult(
      hook: '',
      overallSummary: '',
      entryPointSectionId: 'sec-1',
      features: const [
        NarrateFeature(
          id: 'cache',
          title: 'The cache',
          before: '',
          after: '',
          why: '',
          sectionIds: ['sec-1'],
          risk: null,
        ),
        NarrateFeature(
          id: 'wiring',
          title: 'Wiring it in',
          before: '',
          after: '',
          why: '',
          sectionIds: ['sec-2'],
          risk: null,
        ),
      ],
      references: [
        NarrateFeatureReference(
          fromFeatureId: 'wiring',
          toFeatureId: 'cache',
          viaSymbol: viaSymbol,
          reason: 'Uses the cache.',
        ),
      ],
    );

    test('confirms a reference whose symbol really appears on both sides', () {
      final result = confirmNarrateReferences(
        resultWith('LruCache'),
        sections: [cacheSection, wiringSection],
        diffTextBySectionId: {
          'sec-1': '@@ -1,3 +1,5 @@\n+class LruCache {}\n',
          'sec-2': '@@ -10,2 +10,4 @@\n+  final cache = LruCache();\n',
        },
      );

      expect(result.references.single.confirmed, isTrue);
    });

    test('does not confirm a reference only found on one side (an AI guess with no real match)', () {
      final result = confirmNarrateReferences(
        resultWith('NeverActuallyThere'),
        sections: [cacheSection, wiringSection],
        diffTextBySectionId: {
          'sec-1': '@@ -1,3 +1,5 @@\n+class LruCache {}\n',
          'sec-2': '@@ -10,2 +10,4 @@\n+  final cache = LruCache();\n',
        },
      );

      expect(result.references.single.confirmed, isFalse);
    });

    test('never confirms a reference with an empty symbol', () {
      final result = confirmNarrateReferences(
        resultWith(''),
        sections: [cacheSection, wiringSection],
        diffTextBySectionId: {
          'sec-1': '@@ -1,3 +1,5 @@\n+class LruCache {}\n',
          'sec-2': '@@ -10,2 +10,4 @@\n+  final cache = LruCache();\n',
        },
      );

      expect(result.references.single.confirmed, isFalse);
    });
  });
}
