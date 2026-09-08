import 'agent_context.dart';
import 'models.dart';

enum ReviewWorkspaceTab {
  changeMap,
  files,
  split,
  narrate,
  discussion,
  validation,
}

extension ReviewWorkspaceTabDetails on ReviewWorkspaceTab {
  String get value => switch (this) {
    ReviewWorkspaceTab.changeMap => 'change-map',
    ReviewWorkspaceTab.files => 'files',
    ReviewWorkspaceTab.split => 'split',
    ReviewWorkspaceTab.narrate => 'narrate',
    ReviewWorkspaceTab.discussion => 'discussion',
    ReviewWorkspaceTab.validation => 'validation',
  };

  String get label => switch (this) {
    ReviewWorkspaceTab.changeMap => 'Change map',
    ReviewWorkspaceTab.files => 'Files',
    ReviewWorkspaceTab.split => 'Split',
    ReviewWorkspaceTab.narrate => 'Walkthrough',
    ReviewWorkspaceTab.discussion => 'Discussion',
    ReviewWorkspaceTab.validation => 'Validation',
  };

  static ReviewWorkspaceTab fromValue(String value) =>
      ReviewWorkspaceTab.values.firstWhere(
        (tab) => tab.value == value,
        orElse: () => ReviewWorkspaceTab.files,
      );
}

class ReviewChangeArc {
  final String key;
  final String title;
  final List<String> filePaths;
  final int sectionCount;
  final int resolvedCount;
  final int agentContextCount;
  final int disagreementCount;
  final String? outcomeSummary;

  const ReviewChangeArc({
    required this.key,
    required this.title,
    required this.filePaths,
    required this.sectionCount,
    required this.resolvedCount,
    required this.agentContextCount,
    required this.disagreementCount,
    required this.outcomeSummary,
  });

  int get pendingCount => sectionCount - resolvedCount;
}

List<ReviewChangeArc> buildReviewChangeArcs(
  List<Section> sections,
  Map<String, AgentContext> contextBySectionId,
) {
  final sectionsByArea = <String, List<Section>>{};
  for (final section in sections) {
    sectionsByArea
        .putIfAbsent(_areaForPath(section.filePath), () => [])
        .add(section);
  }

  return sectionsByArea.entries.map((entry) {
    final areaSections = entry.value;
    final filePaths = <String>[];
    for (final section in areaSections) {
      if (!filePaths.contains(section.filePath)) {
        filePaths.add(section.filePath);
      }
    }
    final contexts = areaSections
        .map((section) => contextBySectionId[section.id])
        .whereType<AgentContext>()
        .toList();
    return ReviewChangeArc(
      key: entry.key,
      title: _areaTitle(entry.key),
      filePaths: filePaths,
      sectionCount: areaSections.length,
      resolvedCount: areaSections
          .where((section) => section.status != null)
          .length,
      agentContextCount: contexts.length,
      disagreementCount: contexts
          .where((context) => context.disagreementDetected)
          .length,
      outcomeSummary: contexts.isEmpty ? null : contexts.first.outcomeSummary,
    );
  }).toList();
}

String _areaForPath(String filePath) {
  final parts = filePath.split('/').where((part) => part.isNotEmpty).toList();
  if (parts.length <= 1) return '(root)';
  return parts.take(parts.length > 2 ? 2 : 1).join('/');
}

String _areaTitle(String area) {
  if (area == '(root)') return 'Repository root';
  return area
      .split('/')
      .map(
        (part) => part
            .split(RegExp(r'[-_]'))
            .where((word) => word.isNotEmpty)
            .map((word) => '${word[0].toUpperCase()}${word.substring(1)}')
            .join(' '),
      )
      .join(' / ');
}

class ReviewValidationSurface {
  final String label;
  final String detail;
  final int fileCount;
  final bool hasDirectTestChanges;

  const ReviewValidationSurface({
    required this.label,
    required this.detail,
    required this.fileCount,
    required this.hasDirectTestChanges,
  });
}

List<ReviewValidationSurface> inferValidationSurfaces(List<String> filePaths) {
  final surfaces = <String, List<String>>{};
  for (final path in filePaths) {
    final normalized = path.toLowerCase();
    final label =
        normalized.startsWith('supabase/') ||
            normalized.contains('/api/') ||
            normalized.contains('/functions/')
        ? 'Backend behavior'
        : normalized.endsWith('.css') ||
              normalized.endsWith('.html') ||
              normalized.contains('/web/') ||
              normalized.contains('page.')
        ? 'User interface'
        : normalized.startsWith('docs/') || normalized.endsWith('.md')
        ? 'Documentation'
        : 'Application logic';
    surfaces.putIfAbsent(label, () => []).add(path);
  }

  return surfaces.entries.map((entry) {
    final hasTests = entry.value.any(_isTestPath);
    final detail = switch (entry.key) {
      'Backend behavior' => 'API contracts, permissions, and failure paths',
      'User interface' => 'Responsive layout and interaction behavior',
      'Documentation' => 'Product and engineering guidance',
      _ => 'Runtime behavior and regression coverage',
    };
    return ReviewValidationSurface(
      label: entry.key,
      detail: detail,
      fileCount: entry.value.length,
      hasDirectTestChanges: hasTests,
    );
  }).toList();
}

bool _isTestPath(String path) {
  final normalized = path.toLowerCase();
  return normalized.contains('/test/') ||
      normalized.contains('/tests/') ||
      normalized.contains('/spec/') ||
      normalized.endsWith('_test.dart') ||
      normalized.endsWith('.test.ts') ||
      normalized.endsWith('.test.tsx') ||
      normalized.endsWith('.spec.ts') ||
      normalized.endsWith('.spec.tsx');
}
