import 'package:diffstate/diff.dart';
import 'package:test/test.dart';

void main() {
  group('summarizeDiff', () {
    test('counts added and removed lines', () {
      final stats = summarizeDiff(
        '@@ -10,2 +10,3 @@\n'
        ' unchanged line\n'
        '-old line\n'
        '+new line\n'
        '+another new line',
      );

      expect(stats.additions, 2);
      expect(stats.deletions, 1);
    });

    test('collects trailing hunk-header context', () {
      final stats = summarizeDiff(
        '@@ -10,2 +10,2 @@ class Foo {\n'
        '-a\n'
        '+b\n'
        '@@ -30,1 +30,1 @@ void bar() {\n'
        '-c\n'
        '+d',
      );

      expect(stats.hunkContexts, ['class Foo {', 'void bar() {']);
    });

    test('skips a hunk header with no trailing context', () {
      final stats = summarizeDiff('@@ -1,1 +1,1 @@\n-a\n+b');

      expect(stats.hunkContexts, isEmpty);
    });

    test('treats null diff text as a zero-change file', () {
      final stats = summarizeDiff(null);

      expect(stats.additions, 0);
      expect(stats.deletions, 0);
      expect(stats.hunkContexts, isEmpty);
    });

    test('treats empty diff text the same as null', () {
      final stats = summarizeDiff('');

      expect(stats.additions, 0);
      expect(stats.deletions, 0);
    });
  });
}
