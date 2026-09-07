import 'models.dart';
import 'supabase_client.dart';

/// Finds (or creates, if this is the first time it's been opened) the
/// database row for one PR. Returns that row's id, used to link its
/// sections to it.
Future<String> upsertPullRequest({
  required String owner,
  required String repo,
  required int number,
}) async {
  final row = await supabase
      .from('pull_requests')
      .upsert({
        'owner': owner,
        'repo': repo,
        'number': number,
        'url': 'https://github.com/$owner/$repo/pull/$number',
      }, onConflict: 'owner,repo,number')
      .select()
      .single();
  return row['id'] as String;
}

/// Finds (or creates) the database row for each of a PR's diff chunks.
/// Returns a map from each chunk's stable id to its database row id — the
/// row id is what [review_states] rows actually link to, not the stable
/// id itself.
Future<Map<String, String>> upsertSections({
  required String pullRequestId,
  required List<DiffChunk> chunks,
}) async {
  if (chunks.isEmpty) return {};

  final rows = await supabase
      .from('sections')
      .upsert(
        chunks
            .map(
              (chunk) => {
                'pull_request_id': pullRequestId,
                'file_path': chunk.filePath,
                'stable_id': chunk.stableId,
                'start_line': chunk.startLine,
                'end_line': chunk.endLine,
                'is_simple': chunk.isSimple,
              },
            )
            .toList(),
        onConflict: 'pull_request_id,stable_id',
      )
      .select();

  return {
    for (final row in rows) row['stable_id'] as String: row['id'] as String,
  };
}

/// Loads whatever review decisions the signed-in reviewer has already
/// made for the given section ids. Sections with no decision yet just
/// don't appear in the returned map.
Future<Map<String, ReviewStatus>> loadReviewStates({
  required List<String> sectionIds,
}) async {
  if (sectionIds.isEmpty) return {};

  final reviewerId = supabase.auth.currentUser!.id;
  final rows = await supabase
      .from('review_states')
      .select('section_id, status')
      .eq('reviewer_id', reviewerId)
      .inFilter('section_id', sectionIds);

  return {
    for (final row in rows)
      row['section_id'] as String: ReviewStatusDb.fromDb(
        row['status'] as String,
      ),
  };
}

/// Saves the signed-in reviewer's decision for one section.
Future<void> saveSectionStatus({
  required String sectionId,
  required ReviewStatus status,
}) async {
  final reviewerId = supabase.auth.currentUser!.id;
  await supabase.from('review_states').upsert({
    'section_id': sectionId,
    'reviewer_id': reviewerId,
    'status': status.dbValue,
    'updated_at': DateTime.now().toIso8601String(),
  }, onConflict: 'section_id,reviewer_id');
}

/// Loads whatever private notes the signed-in reviewer has already
/// written for the given section ids -- never anyone else's, enforced by
/// `reviewer_notes`' row-level security, not just this query. A section
/// with no note just doesn't appear in the returned map.
Future<Map<String, String>> loadReviewerNotes({
  required List<String> sectionIds,
}) async {
  if (sectionIds.isEmpty) return {};

  final reviewerId = supabase.auth.currentUser!.id;
  final rows = await supabase
      .from('reviewer_notes')
      .select('section_id, body')
      .eq('reviewer_id', reviewerId)
      .inFilter('section_id', sectionIds);

  return {
    for (final row in rows) row['section_id'] as String: row['body'] as String,
  };
}

/// Saves the signed-in reviewer's private note for one section. An empty
/// (or whitespace-only) [body] deletes the note entirely rather than
/// leaving a blank row behind.
Future<void> saveReviewerNote({
  required String sectionId,
  required String body,
}) async {
  final reviewerId = supabase.auth.currentUser!.id;
  final trimmed = body.trim();
  if (trimmed.isEmpty) {
    await supabase
        .from('reviewer_notes')
        .delete()
        .eq('section_id', sectionId)
        .eq('reviewer_id', reviewerId);
    return;
  }
  await supabase.from('reviewer_notes').upsert({
    'section_id': sectionId,
    'reviewer_id': reviewerId,
    'body': trimmed,
    'updated_at': DateTime.now().toIso8601String(),
  }, onConflict: 'section_id,reviewer_id');
}
