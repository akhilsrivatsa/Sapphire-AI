import 'package:supabase/supabase.dart';

import 'find_usage_contract.dart';
import 'supabase_client.dart';
import 'usage_search.dart';

export 'find_usage_contract.dart';

/// Thrown whenever a usage search couldn't be completed, for any reason --
/// the UI shows one friendly retry message either way.
class FindUsageUnavailable implements Exception {
  final String message;
  const FindUsageUnavailable(this.message);
}

/// Explains how one variable is actually used, given the real lines it was
/// already found on -- see `supabase/functions/find-usage/index.ts` for
/// why the search itself happens client-side, before this is ever called.
class FindUsageClient {
  const FindUsageClient();

  Future<UsageResult> findUsage({
    required String variableName,
    required List<UsageMatch> matches,
  }) async {
    try {
      final response = await supabase.functions.invoke(
        'find-usage',
        body: {
          'variableName': variableName,
          'usages': matches
              .map(
                (m) => {
                  'filePath': m.filePath,
                  'line': m.line,
                  'snippet': m.snippet,
                },
              )
              .toList(),
        },
      );
      return parseUsageResult(
        response.data as Map<String, dynamic>,
        variableName: variableName,
      );
    } on FunctionException catch (e) {
      final details = e.details;
      if (details is Map && details['error'] == 'not_configured') {
        throw const FindUsageUnavailable(
          'Usage search is not set up for this SapphireAI instance yet.',
        );
      }
      throw const FindUsageUnavailable('Could not find usages right now.');
    } on FormatException {
      throw const FindUsageUnavailable('Could not find usages right now.');
    } catch (_) {
      throw const FindUsageUnavailable('Could not find usages right now.');
    }
  }
}
