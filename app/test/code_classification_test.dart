import 'package:diffstate/code_classification_contract.dart';
import 'package:diffstate/models.dart';
import 'package:test/test.dart';

DiffChunk _chunk({
  required String filePath,
  required int startLine,
  required int endLine,
  required String stableId,
}) {
  return DiffChunk(
    filePath: filePath,
    diffText: '',
    startLine: startLine,
    endLine: endLine,
    isSimple: false,
    stableId: stableId,
  );
}

void main() {
  group('isLockfile', () {
    test('recognizes common lockfiles by their exact basename', () {
      expect(isLockfile('package-lock.json'), isTrue);
      expect(isLockfile('frontend/package-lock.json'), isTrue);
      expect(isLockfile('backend/yarn.lock'), isTrue);
      expect(isLockfile('Gemfile.lock'), isTrue);
      expect(isLockfile('go.sum'), isTrue);
    });

    test('does not flag real source files', () {
      expect(isLockfile('lib/checkout.dart'), isFalse);
      expect(isLockfile('package.json'), isFalse);
      expect(isLockfile('src/lockfile_parser.js'), isFalse);
    });
  });


  group('mapClassificationResponse', () {
    test('labels a chunk whose full range is contained by one definition', () {
      final chunk = _chunk(
        filePath: 'lib/checkout.dart',
        startLine: 45,
        endLine: 50,
        stableId: 'chunk-1',
      );
      final response = {
        'files': [
          {
            'path': 'lib/checkout.dart',
            'definitions': [
              {
                'name': 'createCheckout',
                'kind': 'function',
                'startLine': 40,
                'endLine': 60,
              },
            ],
            'references': [],
          },
        ],
      };

      final result = mapClassificationResponse(response, {
        'lib/checkout.dart': [chunk],
      });

      expect(result['chunk-1']?.kind, 'function');
    });

    test(
      'prefers the narrowest enclosing definition when definitions nest',
      () {
        // A chunk inside a method inside a class -- both the class and
        // the method fully contain it, but the method is the specific,
        // useful label. Found live-testing against a real 1400-line file
        // where this picked the outer class every time (first match in
        // list order) instead of the actual method.
        final chunk = _chunk(
          filePath: 'lib/review_page.dart',
          startLine: 773,
          endLine: 780,
          stableId: 'chunk-1',
        );
        final response = {
          'files': [
            {
              'path': 'lib/review_page.dart',
              'definitions': [
                {
                  'name': 'ReviewPage',
                  'kind': 'class',
                  'startLine': 42,
                  'endLine': 1410,
                },
                {
                  'name': '_renderFileLinks',
                  'kind': 'function',
                  'startLine': 770,
                  'endLine': 790,
                },
              ],
              'references': [],
            },
          ],
        };

        final result = mapClassificationResponse(response, {
          'lib/review_page.dart': [chunk],
        });

        expect(result['chunk-1']?.kind, 'function');
      },
    );

    test(
      'leaves a chunk unclassified when no definition contains its whole range',
      () {
        // A whole-new-file chunk spans several functions -- no single
        // definition covers the entire chunk, so it must stay
        // unclassified rather than being mislabeled as whichever
        // definition happens to sit in the middle.
        final chunk = _chunk(
          filePath: 'lib/checkout.dart',
          startLine: 1,
          endLine: 100,
          stableId: 'chunk-1',
        );
        final response = {
          'files': [
            {
              'path': 'lib/checkout.dart',
              'definitions': [
                {
                  'name': 'createCheckout',
                  'kind': 'function',
                  'startLine': 40,
                  'endLine': 60,
                },
              ],
              'references': [],
            },
          ],
        };

        final result = mapClassificationResponse(response, {
          'lib/checkout.dart': [chunk],
        });

        expect(result['chunk-1']?.kind, isNull);
      },
    );

    test('links a definition chunk to a chunk that references it', () {
      final definitionChunk = _chunk(
        filePath: 'lib/checkout.dart',
        startLine: 40,
        endLine: 60,
        stableId: 'def-chunk',
      );
      final callSiteChunk = _chunk(
        filePath: 'test/checkout_test.dart',
        startLine: 10,
        endLine: 20,
        stableId: 'call-chunk',
      );
      final response = {
        'files': [
          {
            'path': 'lib/checkout.dart',
            'definitions': [
              {
                'name': 'createCheckout',
                'kind': 'function',
                'startLine': 40,
                'endLine': 60,
              },
            ],
            'references': [],
          },
          {
            'path': 'test/checkout_test.dart',
            'definitions': [],
            'references': [
              {'name': 'createCheckout', 'line': 15},
            ],
          },
        ],
      };

      final result = mapClassificationResponse(response, {
        'lib/checkout.dart': [definitionChunk],
        'test/checkout_test.dart': [callSiteChunk],
      });

      expect(result['def-chunk']?.relatedStableIds, contains('call-chunk'));
      expect(result['call-chunk']?.relatedStableIds, contains('def-chunk'));
    });

    test('does not link a definition to a reference inside itself', () {
      final chunk = _chunk(
        filePath: 'lib/checkout.dart',
        startLine: 40,
        endLine: 60,
        stableId: 'def-chunk',
      );
      final response = {
        'files': [
          {
            'path': 'lib/checkout.dart',
            'definitions': [
              {
                'name': 'createCheckout',
                'kind': 'function',
                'startLine': 40,
                'endLine': 60,
              },
            ],
            // A recursive call to itself, inside its own body.
            'references': [
              {'name': 'createCheckout', 'line': 50},
            ],
          },
        ],
      };

      final result = mapClassificationResponse(response, {
        'lib/checkout.dart': [chunk],
      });

      expect(result['def-chunk']?.relatedStableIds, isEmpty);
    });

    test('ignores a reference to a name nothing in this PR defines', () {
      final chunk = _chunk(
        filePath: 'lib/checkout.dart',
        startLine: 1,
        endLine: 10,
        stableId: 'chunk-1',
      );
      final response = {
        'files': [
          {
            'path': 'lib/checkout.dart',
            'definitions': [],
            'references': [
              {'name': 'someUnrelatedHelper', 'line': 5},
            ],
          },
        ],
      };

      final result = mapClassificationResponse(response, {
        'lib/checkout.dart': [chunk],
      });

      expect(result['chunk-1']?.kind, isNull);
      expect(result['chunk-1']?.relatedStableIds, isEmpty);
    });

    test('ignores a file in the response with no matching diff chunks', () {
      final response = {
        'files': [
          {
            'path': 'lib/unrelated.dart',
            'definitions': [
              {
                'name': 'foo',
                'kind': 'function',
                'startLine': 1,
                'endLine': 5,
              },
            ],
            'references': [],
          },
        ],
      };

      final result = mapClassificationResponse(response, {});

      expect(result, isEmpty);
    });
  });
}
