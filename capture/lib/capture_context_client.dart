import 'dart:convert';

import 'package:http/http.dart' as http;

/// Writes captured agent context via the `capture-context` Edge Function,
/// authenticated with a personal capture token instead of the Supabase
/// service-role key -- see `create-capture-token`/`capture-context`
/// (`supabase/functions/`) for why this exists. This is the real
/// per-user path; [SupabaseWriter] (the service-role path) stays only
/// until every caller has switched over to a personal token.
class CaptureContextClient {
  final String supabaseUrl;
  final String captureToken;

  CaptureContextClient({
    required this.supabaseUrl,
    required this.captureToken,
  });

  /// Sends every captured section for one PR in a single request.
  /// Returns how many sections the server actually wrote.
  Future<int> capture({
    required String owner,
    required String repo,
    required int number,
    required List<Map<String, dynamic>> sections,
  }) async {
    final res = await http.post(
      Uri.parse('$supabaseUrl/functions/v1/capture-context'),
      headers: {
        'Authorization': 'Bearer $captureToken',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'owner': owner,
        'repo': repo,
        'number': number,
        'sections': sections,
      }),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception(
        'capture-context failed: ${res.statusCode} ${res.body}',
      );
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    return decoded['written'] as int;
  }
}
