import 'models.dart';
import 'usage_search.dart';

/// Same risk levels/reasoning convention as `explain_block_contract.dart`'s
/// `RiskLevel` -- kept as a separate type rather than reused directly so
/// this file stays free of any cross-import, matching how
/// `pr_split_contract.dart` avoids depending on other feature contracts.
/// (`models.dart`/`usage_search.dart` are both pure -- no Supabase/browser
/// dependency -- so importing them here doesn't break that; only
/// `narrate_pr_client.dart` touches Supabase, kept deliberately separate.)
enum FeatureRisk { low, medium, high }

/// A claimed connection between two features. A flat, top-level list on
/// [NarratePrResult] rather than nested under each feature -- nesting it
/// one level deeper was tried first and reliably triggered Groq's
/// `json_validate_failed` on complex nested schemas (see
/// `supabase/functions/narrate-pr/index.ts`'s header comment for the real
/// failure hit live). [confirmed] always starts false straight out of
/// `parseNarratePrResult` -- the Edge Function never receives full diff
/// text, so it has no way to verify its own claim.
/// `confirmNarrateReferences` fills this in for real afterward, using diff
/// text already loaded client-side.
class NarrateFeatureReference {
  final String fromFeatureId;
  final String toFeatureId;
  final String viaSymbol;
  final String reason;
  final bool confirmed;

  const NarrateFeatureReference({
    required this.fromFeatureId,
    required this.toFeatureId,
    required this.viaSymbol,
    required this.reason,
    this.confirmed = false,
  });

  NarrateFeatureReference withConfirmed(bool value) => NarrateFeatureReference(
    fromFeatureId: fromFeatureId,
    toFeatureId: toFeatureId,
    viaSymbol: viaSymbol,
    reason: reason,
    confirmed: value,
  );
}

/// One beat of the story -- a cluster of sections serving one concern.
/// [sectionIds] can span more than one file, or more than one disjoint
/// hunk within the same file, deliberately: a file that serves two
/// unrelated concerns in the same PR should show up across two different
/// features, not be forced into one.
class NarrateFeature {
  final String id;
  final String title;
  final String before;
  final String after;
  final String why;
  final List<String> sectionIds;
  final FeatureRisk? risk;

  const NarrateFeature({
    required this.id,
    required this.title,
    required this.before,
    required this.after,
    required this.why,
    required this.sectionIds,
    required this.risk,
  });
}

/// The full "Walk me through this PR" result: a hook grounded in the real
/// ask when captured agent context was available, an overall summary, the
/// DAG's root section, the ordered features making up the story, and the
/// flat list of edges connecting them.
class NarratePrResult {
  final String hook;
  final String overallSummary;
  final String? entryPointSectionId;
  final List<NarrateFeature> features;
  final List<NarrateFeatureReference> references;

  const NarratePrResult({
    required this.hook,
    required this.overallSummary,
    required this.entryPointSectionId,
    required this.features,
    required this.references,
  });

  NarratePrResult withReferences(List<NarrateFeatureReference> value) =>
      NarratePrResult(
        hook: hook,
        overallSummary: overallSummary,
        entryPointSectionId: entryPointSectionId,
        features: features,
        references: value,
      );
}

/// Parses `narrate-pr`'s JSON response. Kept free of any Supabase/browser
/// import so it's unit-testable against a fixture response without a real
/// network call -- same pattern as `pr_split_contract.dart`. Defensive the
/// same way: a malformed feature or reference is dropped rather than
/// throwing, since one bad entry from the model shouldn't sink the whole
/// story.
NarratePrResult parseNarratePrResult(Map<String, dynamic> json) {
  final hook = json['hook'];
  final overallSummary = json['overallSummary'];
  final entryPointSectionId = json['entryPointSectionId'];

  final rawFeatures = json['features'];
  final features = rawFeatures is List
      ? rawFeatures
            .whereType<Map<String, dynamic>>()
            .map(_parseFeatureOrNull)
            .whereType<NarrateFeature>()
            .toList()
      : <NarrateFeature>[];

  final rawReferences = json['references'];
  final references = rawReferences is List
      ? rawReferences
            .whereType<Map<String, dynamic>>()
            .map(_parseReferenceOrNull)
            .whereType<NarrateFeatureReference>()
            .toList()
      : <NarrateFeatureReference>[];

  return NarratePrResult(
    hook: hook is String ? hook : '',
    overallSummary: overallSummary is String ? overallSummary : '',
    entryPointSectionId: entryPointSectionId is String
        ? entryPointSectionId
        : null,
    features: features,
    references: references,
  );
}

NarrateFeature? _parseFeatureOrNull(Map<String, dynamic> json) {
  final id = json['id'];
  final title = json['title'];
  if (id is! String || title is! String) return null;

  final before = json['before'];
  final after = json['after'];
  final why = json['why'];

  final rawSectionIds = json['sectionIds'];
  final sectionIds = rawSectionIds is List
      ? rawSectionIds.whereType<String>().toList()
      : <String>[];

  return NarrateFeature(
    id: id,
    title: title,
    before: before is String ? before : '',
    after: after is String ? after : '',
    why: why is String ? why : '',
    sectionIds: sectionIds,
    risk: _parseRiskOrNull(json['risk']),
  );
}

NarrateFeatureReference? _parseReferenceOrNull(Map<String, dynamic> json) {
  final fromFeatureId = json['fromFeatureId'];
  final toFeatureId = json['toFeatureId'];
  final viaSymbol = json['viaSymbol'];
  if (fromFeatureId is! String ||
      toFeatureId is! String ||
      viaSymbol is! String) {
    return null;
  }
  final reason = json['reason'];
  return NarrateFeatureReference(
    fromFeatureId: fromFeatureId,
    toFeatureId: toFeatureId,
    viaSymbol: viaSymbol,
    reason: reason is String ? reason : '',
  );
}

FeatureRisk? _parseRiskOrNull(Object? value) => switch (value) {
  'low' => FeatureRisk.low,
  'medium' => FeatureRisk.medium,
  'high' => FeatureRisk.high,
  _ => null,
};

/// Decides, for real, whether each claimed reference between two features
/// is grounded in actual text or just an AI guess -- `narrate-pr` never
/// sees full section content, so it can't confirm its own claim. A
/// reference counts as confirmed only when its `viaSymbol` genuinely
/// appears (as a whole word, deterministic -- see `findUsages`, already
/// built for "Show usage") in at least one real section on *both* sides of
/// the claimed connection. An empty symbol never counts as confirmed --
/// otherwise it would trivially "match" everywhere. Kept as a pure,
/// top-level function (not a `NarratePrClient` method) so it stays
/// unit-testable without a real network call, same reasoning as
/// `findUsages` itself living outside any Supabase-touching class.
NarratePrResult confirmNarrateReferences(
  NarratePrResult result, {
  required List<Section> sections,
  required Map<String, String> diffTextBySectionId,
}) {
  final sectionsByFeatureId = <String, List<Section>>{
    for (final feature in result.features)
      feature.id: sections
          .where((s) => feature.sectionIds.contains(s.id))
          .toList(),
  };

  final updatedReferences = result.references.map((reference) {
    final symbol = reference.viaSymbol.trim();
    if (symbol.isEmpty) return reference.withConfirmed(false);
    final fromSections =
        sectionsByFeatureId[reference.fromFeatureId] ?? const [];
    final toSections = sectionsByFeatureId[reference.toFeatureId] ?? const [];
    final foundOnFromSide = findUsages(
      variableName: symbol,
      sections: fromSections,
      diffTextBySectionId: diffTextBySectionId,
      maxResults: 1,
    ).isNotEmpty;
    final foundOnToSide = findUsages(
      variableName: symbol,
      sections: toSections,
      diffTextBySectionId: diffTextBySectionId,
      maxResults: 1,
    ).isNotEmpty;
    return reference.withConfirmed(foundOnFromSide && foundOnToSide);
  }).toList();

  return result.withReferences(updatedReferences);
}
