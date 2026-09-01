import 'package:diffstate/diagram_view.dart';
import 'package:diffstate/models.dart';
import 'package:test/test.dart';

Section _section({
  required String id,
  required String filePath,
  required int startLine,
}) {
  return Section(
    id: id,
    filePath: filePath,
    startLine: startLine,
    endLine: startLine + 5,
    isSimple: false,
  );
}

void main() {
  group('buildRelationshipDiagram', () {
    test('returns null when there are no related sections', () {
      final center = _section(
        id: 'a',
        filePath: 'lib/checkout.dart',
        startLine: 10,
      );

      expect(buildRelationshipDiagram(center, []), isNull);
    });

    test('includes the center section and every related section', () {
      final center = _section(
        id: 'a',
        filePath: 'lib/checkout.dart',
        startLine: 10,
      );
      final related = [
        _section(id: 'b', filePath: 'test/checkout_test.dart', startLine: 20),
        _section(id: 'c', filePath: 'lib/payment.dart', startLine: 30),
      ];

      final diagram = buildRelationshipDiagram(center, related)!;

      expect(diagram, contains('checkout.dart:10'));
      expect(diagram, contains('checkout_test.dart:20'));
      expect(diagram, contains('payment.dart:30'));
    });

    test('connects every related node to the center with an undirected line', () {
      final center = _section(
        id: 'a',
        filePath: 'lib/checkout.dart',
        startLine: 10,
      );
      final related = [
        _section(id: 'b', filePath: 'test/checkout_test.dart', startLine: 20),
      ];

      final diagram = buildRelationshipDiagram(center, related)!;

      // Undirected on purpose -- "may relate to" doesn't know which side
      // defines and which side calls, so this must not use an arrow
      // (-->) implying a direction that isn't actually known.
      expect(diagram, contains('n0 --- n1'));
      expect(diagram, isNot(contains('-->')));
    });

    test('replaces characters that would break Mermaid node syntax', () {
      final center = _section(
        id: 'a',
        filePath: 'lib/weird"file].dart',
        startLine: 1,
      );
      final related = [
        _section(id: 'b', filePath: 'lib/other.dart', startLine: 2),
      ];

      final diagram = buildRelationshipDiagram(center, related)!;

      expect(diagram, isNot(contains('"file]')));
    });

    test('produces valid flowchart syntax with a distinct center node style', () {
      final center = _section(
        id: 'a',
        filePath: 'lib/checkout.dart',
        startLine: 10,
      );
      final related = [
        _section(id: 'b', filePath: 'lib/payment.dart', startLine: 20),
      ];

      final diagram = buildRelationshipDiagram(center, related)!;

      expect(diagram, startsWith('flowchart LR'));
      expect(diagram, contains('classDef centerNode'));
      expect(diagram, contains('class n0 centerNode'));
    });
  });
}
