import 'package:diffstate/models.dart';
import 'package:diffstate/review_workspace.dart';
import 'package:test/test.dart';

void main() {
  test('groups changed sections into stable workspace arcs', () {
    final sections = [
      Section(
        id: 'one',
        filePath: 'app/lib/review_page.dart',
        startLine: 1,
        endLine: 3,
        isSimple: false,
        status: ReviewStatus.lgtm,
      ),
      Section(
        id: 'two',
        filePath: 'app/lib/models.dart',
        startLine: 5,
        endLine: 8,
        isSimple: false,
      ),
      Section(
        id: 'three',
        filePath: 'app/web/styles.css',
        startLine: 10,
        endLine: 14,
        isSimple: false,
      ),
    ];

    final arcs = buildReviewChangeArcs(sections, const {});

    expect(arcs.map((arc) => arc.title), ['App / Lib', 'App / Web']);
    expect(arcs.first.filePaths, [
      'app/lib/review_page.dart',
      'app/lib/models.dart',
    ]);
    expect(arcs.first.sectionCount, 2);
    expect(arcs.first.resolvedCount, 1);
    expect(arcs.first.pendingCount, 1);
  });

  test('infers review surfaces without claiming unreported checks', () {
    final surfaces = inferValidationSurfaces([
      'app/web/styles.css',
      'app/test/review_workspace_test.dart',
      'supabase/functions/review/index.ts',
      'docs/review.md',
    ]);

    expect(surfaces.map((surface) => surface.label), [
      'User interface',
      'Application logic',
      'Backend behavior',
      'Documentation',
    ]);
    expect(
      surfaces
          .firstWhere((surface) => surface.label == 'Application logic')
          .hasDirectTestChanges,
      isTrue,
    );
  });
}
