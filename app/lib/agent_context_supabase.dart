import 'agent_context.dart';
import 'agent_context_manifest.dart';
import 'models.dart';
import 'supabase_client.dart';

/// Loads captured agent context from Supabase (`ai_contexts` and its two
/// child tables) instead of the git-committed `.diffstate/agent-context.json`
/// sidecar `loadAgentContextManifest` reads. Same return shape (a map
/// from a diff chunk's stable id to its `AgentContext`), matched the
/// same way (`matchDiffChunk`), so callers don't need to know or care
/// which source produced the result.
///
/// Real access control, unlike the sidecar file: this only ever returns
/// what row-level security allows a signed-in user to read.
Future<Map<String, AgentContext>> loadAgentContextFromSupabase(
  String pullRequestId,
  Map<String, List<DiffChunk>> chunksByFilePath,
) async {
  final contextRows = await supabase
      .from('ai_contexts')
      .select()
      .eq('pull_request_id', pullRequestId);
  if (contextRows.isEmpty) return {};

  final contextIds = contextRows.map((row) => row['id'] as String).toList();

  final activityRows = await supabase
      .from('ai_context_activities')
      .select()
      .inFilter('ai_context_id', contextIds)
      .order('position');
  final activitiesByContextId = <String, List<Map<String, dynamic>>>{};
  for (final row in activityRows) {
    activitiesByContextId
        .putIfAbsent(row['ai_context_id'] as String, () => [])
        .add(row);
  }

  final evidenceRows = await supabase
      .from('ai_context_evidence')
      .select()
      .inFilter('ai_context_id', contextIds)
      .order('position');
  final evidenceByContextId = <String, List<Map<String, dynamic>>>{};
  for (final row in evidenceRows) {
    evidenceByContextId
        .putIfAbsent(row['ai_context_id'] as String, () => [])
        .add(row);
  }

  final result = <String, AgentContext>{};
  for (final row in contextRows) {
    final filePath = row['file_path'] as String;
    final startLine = row['start_line'] as int?;

    // A captured row that can't be matched to exactly one diff chunk
    // (most commonly: the file now has more than one separate diff
    // section, and this row has no start_line to disambiguate -- a
    // known capture-tool limitation, see capture/README.md) shouldn't
    // take down every other section's agent context with it. Skip just
    // this one row.
    final DiffChunk chunk;
    try {
      chunk = matchDiffChunk(filePath, startLine, chunksByFilePath);
    } catch (_) {
      continue;
    }

    final contextId = row['id'] as String;
    result[chunk.stableId] = AgentContext(
      agentName: row['agent_name'] as String,
      modelName: row['model_name'] as String,
      capturedAtLabel: row['captured_at'] as String,
      prompt: row['prompt'] as String,
      promptVersion: row['prompt_version'] as int,
      reasoningSummary: row['reasoning_summary'] as String,
      outcomeSummary: row['outcome_summary'] as String,
      confidenceLabel: row['confidence_label'] as String,
      provenance: _provenanceFromDb(row['provenance'] as String),
      disagreementDetected: row['disagreement_detected'] as bool? ?? false,
      disagreementSummary: row['disagreement_summary'] as String?,
      activities: (activitiesByContextId[contextId] ?? const [])
          .map(_activityFromRow)
          .toList(),
      evidence: (evidenceByContextId[contextId] ?? const [])
          .map(_evidenceFromRow)
          .toList(),
    );
  }
  return result;
}

CodeProvenance _provenanceFromDb(String value) => switch (value) {
  'agent' => CodeProvenance.agentGenerated,
  'human' => CodeProvenance.humanEdited,
  'mixed' => CodeProvenance.mixed,
  _ => throw FormatException('Unknown provenance from database: $value'),
};

AgentActivity _activityFromRow(Map<String, dynamic> row) => AgentActivity(
  kind: _activityKindFromDb(row['kind'] as String),
  title: row['title'] as String,
  detail: row['detail'] as String,
  timeLabel: row['time_label'] as String,
  command: row['command'] as String?,
);

AgentActivityKind _activityKindFromDb(String value) => switch (value) {
  'prompt' => AgentActivityKind.prompt,
  'plan' => AgentActivityKind.plan,
  'tool' => AgentActivityKind.tool,
  'decision' => AgentActivityKind.decision,
  'edit' => AgentActivityKind.edit,
  'check' => AgentActivityKind.check,
  _ => throw FormatException('Unknown activity kind from database: $value'),
};

AgentEvidence _evidenceFromRow(Map<String, dynamic> row) => AgentEvidence(
  label: row['label'] as String,
  detail: row['detail'] as String,
  filePath: row['file_path'] as String,
  locationLabel: row['location_label'] as String,
);
