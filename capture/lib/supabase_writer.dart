import 'dart:convert';

import 'package:http/http.dart' as http;

/// Writes captured agent context to Supabase's `ai_contexts` (and its two
/// child tables) instead of a git-committed file -- real access control
/// (row-level security, same as everything else in this project) instead
/// of a file anyone with repo read access can read forever.
///
/// Uses the Supabase **service role key**, not a signed-in user's
/// session -- a CLI tool has no browser to run the GitHub OAuth flow
/// through, so it authenticates as a trusted caller instead, the same
/// way the GitHub App's Edge Functions hold a trusted secret rather than
/// impersonating a specific person. Never share this key or commit it
/// anywhere; it bypasses row-level security entirely.
class SupabaseWriter {
  final String supabaseUrl;
  final String serviceRoleKey;

  SupabaseWriter({required this.supabaseUrl, required this.serviceRoleKey});

  Map<String, String> get _headers => {
    'apikey': serviceRoleKey,
    'Authorization': 'Bearer $serviceRoleKey',
    'Content-Type': 'application/json',
  };

  /// Finds or creates the `pull_requests` row for one PR, returning its id.
  Future<String> upsertPullRequest({required String owner, required String repo, required int number}) async {
    final res = await http.post(
      Uri.parse('$supabaseUrl/rest/v1/pull_requests?on_conflict=owner,repo,number'),
      headers: {..._headers, 'Prefer': 'resolution=merge-duplicates,return=representation'},
      body: jsonEncode({
        'owner': owner,
        'repo': repo,
        'number': number,
        'url': 'https://github.com/$owner/$repo/pull/$number',
      }),
    );
    _checkOk(res, 'upsert pull_requests');
    final rows = jsonDecode(res.body) as List;
    return rows.single['id'] as String;
  }

  /// Writes one captured section's agent context, replacing whatever was
  /// previously captured for the same (pull request, file, start line) --
  /// a plain delete-then-insert rather than an upsert, since a `null`
  /// `start_line` (the common case: one entry per file) doesn't collide
  /// against itself under Postgres's normal unique-constraint semantics,
  /// where every `null` is considered distinct from every other `null`.
  Future<void> writeSection({
    required String pullRequestId,
    required Map<String, dynamic> section,
  }) async {
    final filePath = section['filePath'] as String;
    final startLine = section['startLine'] as int?;

    await _deleteExisting(pullRequestId: pullRequestId, filePath: filePath, startLine: startLine);

    final insertRes = await http.post(
      Uri.parse('$supabaseUrl/rest/v1/ai_contexts'),
      headers: {..._headers, 'Prefer': 'return=representation'},
      body: jsonEncode({
        'pull_request_id': pullRequestId,
        'file_path': filePath,
        'start_line': startLine,
        'agent_name': section['agentName'],
        'model_name': section['modelName'],
        'captured_at': section['capturedAtLabel'],
        'prompt_version': section['promptVersion'],
        'prompt': section['prompt'],
        'reasoning_summary': section['reasoningSummary'],
        'outcome_summary': section['outcomeSummary'],
        'confidence_label': section['confidenceLabel'],
        'provenance': section['provenance'],
        'disagreement_detected': section['disagreementDetected'] ?? false,
        'disagreement_summary': section['disagreementSummary'],
      }),
    );
    _checkOk(insertRes, 'insert ai_contexts for $filePath');
    final contextId = (jsonDecode(insertRes.body) as List).single['id'] as String;

    final activities = (section['activities'] as List).cast<Map<String, dynamic>>();
    for (var i = 0; i < activities.length; i++) {
      final activity = activities[i];
      final res = await http.post(
        Uri.parse('$supabaseUrl/rest/v1/ai_context_activities'),
        headers: _headers,
        body: jsonEncode({
          'ai_context_id': contextId,
          'position': i,
          'kind': activity['kind'],
          'title': activity['title'],
          'detail': activity['detail'],
          'time_label': activity['timeLabel'],
          'command': activity['command'],
        }),
      );
      _checkOk(res, 'insert ai_context_activities for $filePath');
    }

    final evidence = (section['evidence'] as List).cast<Map<String, dynamic>>();
    for (var i = 0; i < evidence.length; i++) {
      final item = evidence[i];
      final res = await http.post(
        Uri.parse('$supabaseUrl/rest/v1/ai_context_evidence'),
        headers: _headers,
        body: jsonEncode({
          'ai_context_id': contextId,
          'position': i,
          'label': item['label'],
          'detail': item['detail'],
          'file_path': item['filePath'],
          'location_label': item['locationLabel'],
        }),
      );
      _checkOk(res, 'insert ai_context_evidence for $filePath');
    }
  }

  Future<void> _deleteExisting({required String pullRequestId, required String filePath, required int? startLine}) async {
    final startLineFilter = startLine == null ? 'is.null' : 'eq.$startLine';
    final res = await http.delete(
      Uri.parse(
        '$supabaseUrl/rest/v1/ai_contexts'
        '?pull_request_id=eq.$pullRequestId&file_path=eq.${Uri.encodeComponent(filePath)}&start_line=$startLineFilter',
      ),
      headers: _headers,
    );
    _checkOk(res, 'delete existing ai_contexts for $filePath');
  }

  void _checkOk(http.Response res, String action) {
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Failed to $action: ${res.statusCode} ${res.body}');
    }
  }
}
