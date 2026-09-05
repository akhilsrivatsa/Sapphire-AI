import 'package:supabase/supabase.dart';

import 'supabase_client.dart';

/// Thrown whenever a capture-token action couldn't be completed, for any
/// reason -- the UI shows one friendly message either way.
class CaptureTokenUnavailable implements Exception {
  final String message;
  const CaptureTokenUnavailable(this.message);
}

/// A capture token's metadata -- never the raw token value itself, which
/// is only ever known at the moment it's created (see [createCaptureToken]).
class CaptureTokenSummary {
  final String id;
  final String? label;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
  final DateTime? revokedAt;

  const CaptureTokenSummary({
    required this.id,
    required this.label,
    required this.createdAt,
    required this.lastUsedAt,
    required this.revokedAt,
  });

  bool get isRevoked => revokedAt != null;

  factory CaptureTokenSummary.fromRow(Map<String, dynamic> row) =>
      CaptureTokenSummary(
        id: row['id'] as String,
        label: row['label'] as String?,
        createdAt: DateTime.parse(row['created_at'] as String),
        lastUsedAt: row['last_used_at'] == null
            ? null
            : DateTime.parse(row['last_used_at'] as String),
        revokedAt: row['revoked_at'] == null
            ? null
            : DateTime.parse(row['revoked_at'] as String),
      );
}

/// Lists the signed-in user's own capture tokens (RLS already scopes this
/// to just them) -- newest first.
Future<List<CaptureTokenSummary>> listCaptureTokens() async {
  final rows = await supabase
      .from('capture_tokens')
      .select()
      .order('created_at', ascending: false);
  return rows.map(CaptureTokenSummary.fromRow).toList();
}

/// Generates a new personal capture token via `create-capture-token` --
/// see that function for why this exists. Returns the raw token, shown
/// to the caller exactly once; only its hash is ever stored.
Future<String> createCaptureToken({String? label}) async {
  try {
    final response = await supabase.functions.invoke(
      'create-capture-token',
      body: {'label': ?label},
    );
    final data = response.data as Map<String, dynamic>;
    return data['token'] as String;
  } catch (_) {
    throw const CaptureTokenUnavailable(
      'Could not generate a token right now.',
    );
  }
}

/// Revokes a capture token -- it stops working immediately, but the row
/// (and its usage history) stays visible rather than being deleted.
Future<void> revokeCaptureToken(String id) async {
  try {
    await supabase
        .from('capture_tokens')
        .update({'revoked_at': DateTime.now().toIso8601String()})
        .eq('id', id);
  } on PostgrestException {
    throw const CaptureTokenUnavailable('Could not revoke that token right now.');
  }
}
