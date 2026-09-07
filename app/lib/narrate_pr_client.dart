import 'package:supabase/supabase.dart';

import 'diff.dart';
import 'models.dart';
import 'narrate_pr_contract.dart';
import 'supabase_client.dart';

export 'narrate_pr_contract.dart';

/// Thrown whenever a narrative couldn't be computed, for any reason -- the
/// UI shows one friendly retry message either way, same as
/// `SplitPrUnavailable`.
class NarratePrUnavailable implements Exception {
  final String message;
  const NarratePrUnavailable(this.message);
}

/// One real prompt/reasoning pair captured for a section, keyed to the
/// file it belongs to -- what `narrate-pr` grounds the hook in when it's
/// available. See `review_page.dart`'s `_overallGoalHints`/
/// `_aiHintByFilePath` for the file-deduped versions `split-pr` uses;
/// this one stays per-section since `narrate-pr` wants the real spread of
/// captured context, not a capped, deduplicated summary.
typedef NarrateAgentContextEntry = ({
  String filePath,
  String prompt,
  String reasoning,
});

/// Computes ("Walk me through this PR") and locally verifies a PR's
/// narrative. See `supabase/functions/narrate-pr/index.ts` for why only
/// lightweight per-section stats are sent, never full section content.
class NarratePrClient {
  const NarratePrClient();

  /// [statsBySectionId] and [diffTextBySectionId] must cover every id in
  /// [sections]. [aiHintBySectionId] and [agentContext] are optional, real
  /// captured AI agent context (Phase 11) -- present only for a PR built
  /// with a coding agent whose session got captured; the narrative still
  /// generates fully without either.
  Future<NarratePrResult> narratePr({
    required List<Section> sections,
    required Map<String, FileChangeStats> statsBySectionId,
    required Map<String, String> diffTextBySectionId,
    Map<String, String> aiHintBySectionId = const {},
    List<NarrateAgentContextEntry> agentContext = const [],
  }) async {
    try {
      final response = await supabase.functions.invoke(
        'narrate-pr',
        body: {
          'sections': sections.map((section) {
            final stats =
                statsBySectionId[section.id] ??
                const FileChangeStats(
                  additions: 0,
                  deletions: 0,
                  hunkContexts: [],
                );
            return {
              'sectionId': section.id,
              'filePath': section.filePath,
              'additions': stats.additions,
              'deletions': stats.deletions,
              'hunkContext': stats.hunkContexts.firstOrNull,
              'isSimple': section.isSimple,
              'aiHint': ?aiHintBySectionId[section.id],
            };
          }).toList(),
          'agentContext': agentContext
              .map(
                (entry) => {
                  'filePath': entry.filePath,
                  'prompt': entry.prompt,
                  'reasoning': entry.reasoning,
                },
              )
              .toList(),
        },
      );
      final parsed = parseNarratePrResult(
        response.data as Map<String, dynamic>,
      );
      return confirmNarrateReferences(
        parsed,
        sections: sections,
        diffTextBySectionId: diffTextBySectionId,
      );
    } on FunctionException catch (e) {
      final details = e.details;
      if (details is Map && details['error'] == 'not_configured') {
        throw const NarratePrUnavailable(
          'Walking through a PR is not set up for this SapphireAI instance yet.',
        );
      }
      throw const NarratePrUnavailable(
        'Could not walk through this PR right now.',
      );
    } on FormatException {
      throw const NarratePrUnavailable(
        'Could not walk through this PR right now.',
      );
    } catch (_) {
      throw const NarratePrUnavailable(
        'Could not walk through this PR right now.',
      );
    }
  }
}
