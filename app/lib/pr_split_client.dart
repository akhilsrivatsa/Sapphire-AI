import 'package:supabase/supabase.dart';

import 'diff.dart';
import 'pr_split_contract.dart';
import 'supabase_client.dart';

export 'pr_split_contract.dart';

/// Thrown whenever a split couldn't be computed, for any reason -- the UI
/// shows one friendly retry message either way.
class SplitPrUnavailable implements Exception {
  final String message;
  const SplitPrUnavailable(this.message);
}

/// Proposes splitting a PR's changed files into smaller, independently
/// reviewable logical groups -- see
/// `supabase/functions/split-pr/index.ts` for why only lightweight
/// per-file stats are sent, never full file content.
class SplitPrClient {
  const SplitPrClient();

  /// [aiHintByFilePath] and [overallGoalHints] are optional, real
  /// captured AI agent context (Phase 11) -- present only for a PR that
  /// was actually built with a coding agent whose session got captured.
  /// See `supabase/functions/split-pr/index.ts` for how they're used to
  /// ground the split in the PR's real intent.
  Future<PrSplitResult> splitPr({
    required Map<String, FileChangeStats> statsByFilePath,
    Map<String, String> aiHintByFilePath = const {},
    List<String> overallGoalHints = const [],
  }) async {
    try {
      final response = await supabase.functions.invoke(
        'split-pr',
        body: {
          'files': statsByFilePath.entries
              .map(
                (entry) => {
                  'path': entry.key,
                  'additions': entry.value.additions,
                  'deletions': entry.value.deletions,
                  'hunkContexts': entry.value.hunkContexts,
                  'aiHint': ?aiHintByFilePath[entry.key],
                },
              )
              .toList(),
          'overallGoalHints': overallGoalHints,
        },
      );
      return parseSplitPrResult(response.data as Map<String, dynamic>);
    } on FunctionException catch (e) {
      final details = e.details;
      if (details is Map && details['error'] == 'not_configured') {
        throw const SplitPrUnavailable(
          'Splitting a PR is not set up for this SapphireAI instance yet.',
        );
      }
      throw const SplitPrUnavailable('Could not split this PR right now.');
    } on FormatException {
      throw const SplitPrUnavailable('Could not split this PR right now.');
    } catch (_) {
      throw const SplitPrUnavailable('Could not split this PR right now.');
    }
  }
}
