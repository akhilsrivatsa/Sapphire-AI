import 'package:test/test.dart';
import 'package:diffstate/tree_sitter/code_analysis.dart';
import 'package:diffstate/tree_sitter/syntax_node.dart';

/// Builds a node with no children, for leaf pieces like an identifier.
SyntaxNode _leaf(String type, String text, int line) {
  return SyntaxNode(
    type: type,
    text: text,
    startLine: line,
    endLine: line,
    children: [],
  );
}

void main() {
  group('findDefinitions', () {
    test('finds a top-level function by its identifier child', () {
      // Mimics the general shape most grammars use: a declaration node
      // whose first identifier-typed child is the thing's own name.
      final function = SyntaxNode(
        type: 'function_declaration',
        text: 'void calculateTotal() { ... }',
        startLine: 4,
        endLine: 9,
        children: [_leaf('identifier', 'calculateTotal', 4)],
      );
      final root = SyntaxNode(
        type: 'program',
        text: '',
        startLine: 0,
        endLine: 9,
        children: [function],
      );

      final defs = findDefinitions(root);

      expect(defs, hasLength(1));
      expect(defs.single.name, 'calculateTotal');
      expect(defs.single.kind, 'function');
      expect(defs.single.startLine, 4);
      expect(defs.single.endLine, 9);
    });

    test('finds a class and a method nested inside it, each separately', () {
      final method = SyntaxNode(
        type: 'method_definition',
        text: 'save() { ... }',
        startLine: 3,
        endLine: 5,
        children: [_leaf('identifier', 'save', 3)],
      );
      final classNode = SyntaxNode(
        type: 'class_declaration',
        text: 'class Section { ... }',
        startLine: 1,
        endLine: 6,
        children: [_leaf('identifier', 'Section', 1), method],
      );
      final root = SyntaxNode(
        type: 'program',
        text: '',
        startLine: 0,
        endLine: 6,
        children: [classNode],
      );

      final defs = findDefinitions(root);

      expect(defs, hasLength(2));
      expect(defs.map((d) => d.name), containsAll(['Section', 'save']));
      expect(defs.firstWhere((d) => d.name == 'Section').kind, 'class');
      expect(defs.firstWhere((d) => d.name == 'save').kind, 'function');
    });

    test('skips a declaration node with no identifier child', () {
      final anonymous = SyntaxNode(
        type: 'function_declaration',
        text: '() => null',
        startLine: 2,
        endLine: 2,
        children: [], // no identifier -- e.g. an anonymous function literal
      );
      final root = SyntaxNode(
        type: 'program',
        text: '',
        startLine: 0,
        endLine: 2,
        children: [anonymous],
      );

      expect(findDefinitions(root), isEmpty);
    });

    test('classifies a variable and an assignment as "variable"', () {
      final variable = SyntaxNode(
        type: 'variable_declaration',
        text: 'var count = 0;',
        startLine: 1,
        endLine: 1,
        children: [_leaf('identifier', 'count', 1)],
      );
      final assignment = SyntaxNode(
        type: 'assignment_expression',
        text: 'total = 0',
        startLine: 2,
        endLine: 2,
        children: [_leaf('identifier', 'total', 2)],
      );
      final root = SyntaxNode(
        type: 'program',
        text: '',
        startLine: 0,
        endLine: 2,
        children: [variable, assignment],
      );

      final defs = findDefinitions(root);

      expect(defs.every((d) => d.kind == 'variable'), isTrue);
    });
  });

  group('enclosingDefinition', () {
    test('prefers the smallest enclosing range when definitions nest', () {
      final defs = [
        CodeDefinition(
          name: 'Section',
          kind: 'class',
          startLine: 1,
          endLine: 20,
        ),
        CodeDefinition(
          name: 'save',
          kind: 'function',
          startLine: 5,
          endLine: 8,
        ),
      ];

      final result = enclosingDefinition(defs, 6);

      expect(result?.name, 'save'); // the inner method, not the outer class
    });

    test('falls back to the only enclosing definition when nothing nests', () {
      final defs = [
        CodeDefinition(
          name: 'Section',
          kind: 'class',
          startLine: 1,
          endLine: 20,
        ),
      ];

      expect(enclosingDefinition(defs, 15)?.name, 'Section');
    });

    test('returns null when the line falls outside every definition', () {
      final defs = [
        CodeDefinition(
          name: 'Section',
          kind: 'class',
          startLine: 1,
          endLine: 20,
        ),
      ];

      expect(enclosingDefinition(defs, 25), isNull);
    });
  });

  group('plausiblyReferences', () {
    test('matches a whole-word occurrence of the name', () {
      expect(
        plausiblyReferences('return calculateTotal(items);', 'calculateTotal'),
        isTrue,
      );
    });

    test(
      'does not match a name that only appears as part of a longer identifier',
      () {
        // "total" should not "find" a reference inside "calculateTotal" --
        // otherwise short/common names would produce false relationships.
        expect(
          plausiblyReferences('return calculateTotal(items);', 'total'),
          isFalse,
        );
      },
    );

    test('does not match when the name is absent entirely', () {
      expect(
        plausiblyReferences('return other(items);', 'calculateTotal'),
        isFalse,
      );
    });
  });
}
