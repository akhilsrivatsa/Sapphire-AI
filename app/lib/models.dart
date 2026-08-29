/// A reviewer's decision on one section of a diff.
enum ReviewStatus { lgtm, needsChanges, deferred }

extension ReviewStatusDb on ReviewStatus {
  /// The text value stored in the database for this status.
  String get dbValue => switch (this) {
    ReviewStatus.lgtm => 'lgtm',
    ReviewStatus.needsChanges => 'needs_changes',
    ReviewStatus.deferred => 'deferred',
  };

  /// The text shown to the reviewer in the UI for this status.
  String get label => switch (this) {
    ReviewStatus.lgtm => 'LGTM',
    ReviewStatus.needsChanges => 'Needs changes',
    ReviewStatus.deferred => 'Deferred',
  };

  /// Converts a status back from the database's text value. Throws if given
  /// anything else, since that would mean the database has a value this
  /// app doesn't know about.
  static ReviewStatus fromDb(String value) => switch (value) {
    'lgtm' => ReviewStatus.lgtm,
    'needs_changes' => ReviewStatus.needsChanges,
    'deferred' => ReviewStatus.deferred,
    _ => throw ArgumentError('Unknown review status: $value'),
  };
}

/// A block of changed lines in one file, parsed out of a diff, before it's
/// been saved anywhere as a [Section].
class DiffChunk {
  final String filePath;
  final String diffText;
  final int startLine;
  final int endLine;

  /// Whether this chunk is small/trivial enough to offer a one-click
  /// "quick approve" instead of the full review flow.
  final bool isSimple;

  /// A stable id for this exact chunk of text, so it can be matched back up
  /// with a saved [Section] across page loads.
  final String stableId;

  DiffChunk({
    required this.filePath,
    required this.diffText,
    required this.startLine,
    required this.endLine,
    required this.isSimple,
    required this.stableId,
  });
}

/// The saved, reviewable version of a [DiffChunk] — has a database id, and
/// (for whichever reviewer is currently signed in) whatever status has
/// already been set for it, if any.
class Section {
  final String id;
  final String filePath;
  final int startLine;
  final int endLine;
  final bool isSimple;

  /// What kind of code this section touches, if tree-sitter could work it
  /// out -- 'function' | 'class' | 'variable' | null (not determined,
  /// e.g. an unsupported language or a parse failure). A best-effort
  /// label, not a guarantee.
  final String? codeKind;

  /// Ids of other sections in this same PR that plausibly relate to this
  /// one -- e.g. a changed function and a call site that uses it, both
  /// touched by the same PR. A suggestion to help pick a sensible review
  /// order, not a guarantee.
  final Set<String> relatedSectionIds;

  /// Null means this reviewer hasn't made a decision on this section yet.
  ReviewStatus? status;

  Section({
    required this.id,
    required this.filePath,
    required this.startLine,
    required this.endLine,
    required this.isSimple,
    this.codeKind,
    Set<String>? relatedSectionIds,
    this.status,
  }) : relatedSectionIds = relatedSectionIds ?? {};
}
