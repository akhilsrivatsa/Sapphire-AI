import 'package:supabase/supabase.dart';

import 'explain_block_contract.dart';
import 'supabase_client.dart';

export 'explain_block_contract.dart';

/// Thrown whenever an explanation couldn't be produced, for any reason
/// (not configured, rate limited, a bad response) -- the UI shows one
/// friendly retry message either way, since none of these are something a
/// reviewer can act on differently.
class ExplainBlockUnavailable implements Exception {
  final String message;
  const ExplainBlockUnavailable(this.message);
}

/// Explains one selected block of a diff, on demand -- see
/// `supabase/functions/explain-block/index.ts` for why this exists and
/// how it's scoped. Never called automatically; only when a reviewer
/// explicitly asks about a section, optionally about one specific
/// variable within it.
class ExplainBlockClient {
  const ExplainBlockClient();

  Future<ExplainBlockResult> explain({
    required String filePath,
    required String content,
    required int startLine,
    required int endLine,
    String? variableName,
  }) async {
    try {
      final response = await supabase.functions.invoke(
        'explain-block',
        body: {
          'filePath': filePath,
          'content': content,
          'startLine': startLine,
          'endLine': endLine,
          'variableName': ?variableName,
        },
      );
      return parseExplainBlockResult(response.data as Map<String, dynamic>);
    } on FunctionException catch (e) {
      final details = e.details;
      if (details is Map && details['error'] == 'not_configured') {
        throw const ExplainBlockUnavailable(
          'Explanations are not set up for this SapphireAI instance yet.',
        );
      }
      throw const ExplainBlockUnavailable(
        'Could not get an explanation right now.',
      );
    } on FormatException {
      throw const ExplainBlockUnavailable(
        'Could not get an explanation right now.',
      );
    } catch (_) {
      throw const ExplainBlockUnavailable(
        'Could not get an explanation right now.',
      );
    }
  }
}
