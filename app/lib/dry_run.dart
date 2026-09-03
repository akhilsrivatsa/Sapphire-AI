import 'package:supabase/supabase.dart';

import 'dry_run_contract.dart';
import 'supabase_client.dart';

export 'dry_run_contract.dart';

/// Thrown whenever a dry-run simulation couldn't be produced, for any
/// reason -- the UI shows one friendly retry message either way.
class DryRunUnavailable implements Exception {
  final String message;
  const DryRunUnavailable(this.message);
}

/// Simulates one selected block of a diff against sample inputs, on
/// demand -- see `supabase/functions/dry-run-trace/index.ts` for why this
/// is a simulation, not real code execution.
class DryRunClient {
  const DryRunClient();

  Future<DryRunResult> dryRun({
    required String filePath,
    required String content,
    required int startLine,
    required int endLine,
    String? inputsText,
  }) async {
    try {
      final response = await supabase.functions.invoke(
        'dry-run-trace',
        body: {
          'filePath': filePath,
          'content': content,
          'startLine': startLine,
          'endLine': endLine,
          'inputsText': ?inputsText,
        },
      );
      return parseDryRunResult(response.data as Map<String, dynamic>);
    } on FunctionException catch (e) {
      final details = e.details;
      if (details is Map && details['error'] == 'not_configured') {
        throw const DryRunUnavailable(
          'Dry run is not set up for this SapphireAI instance yet.',
        );
      }
      throw const DryRunUnavailable('Could not run a simulation right now.');
    } on FormatException {
      throw const DryRunUnavailable('Could not run a simulation right now.');
    } catch (_) {
      throw const DryRunUnavailable('Could not run a simulation right now.');
    }
  }
}
