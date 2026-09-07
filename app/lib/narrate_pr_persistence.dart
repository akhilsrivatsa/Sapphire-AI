import 'narrate_pr_contract.dart';
import 'supabase_client.dart';

/// Loads a previously-computed PR narrative from Supabase (`pr_narratives`
/// and its child tables), if one exists -- null means no reviewer has
/// walked through this PR yet, not that computing one failed. Same
/// delete-then-insert caching shape as `pr_split_persistence.dart`, just
/// with two extra child tables (`pr_narrative_feature_sections` for the
/// sections each feature spans, `pr_narrative_references` for the flat
/// edge list between features).
Future<NarratePrResult?> loadPrNarrative(String pullRequestId) async {
  final narrativeRows = await supabase
      .from('pr_narratives')
      .select()
      .eq('pull_request_id', pullRequestId)
      .limit(1);
  if (narrativeRows.isEmpty) return null;
  final narrative = narrativeRows.first;
  final narrativeId = narrative['id'] as String;
  final hook = narrative['hook'] as String? ?? '';
  final overallSummary = narrative['overall_summary'] as String? ?? '';
  final entryPointSectionId = narrative['entry_point_section_id'] as String?;

  final featureRows = await supabase
      .from('pr_narrative_features')
      .select()
      .eq('pr_narrative_id', narrativeId)
      .order('position');
  if (featureRows.isEmpty) {
    return NarratePrResult(
      hook: hook,
      overallSummary: overallSummary,
      entryPointSectionId: entryPointSectionId,
      features: const [],
      references: const [],
    );
  }

  final featureRowIds = featureRows.map((row) => row['id'] as String).toList();
  final modelIdByRowId = {
    for (final row in featureRows)
      row['id'] as String: row['model_feature_id'] as String,
  };

  final sectionRows = await supabase
      .from('pr_narrative_feature_sections')
      .select()
      .inFilter('pr_narrative_feature_id', featureRowIds);
  final sectionIdsByFeatureRowId = <String, List<String>>{};
  for (final row in sectionRows) {
    sectionIdsByFeatureRowId
        .putIfAbsent(row['pr_narrative_feature_id'] as String, () => [])
        .add(row['section_id'] as String);
  }

  final referenceRows = await supabase
      .from('pr_narrative_references')
      .select()
      .inFilter('from_feature_id', featureRowIds);
  final references = <NarrateFeatureReference>[];
  for (final row in referenceRows) {
    final fromModelId = modelIdByRowId[row['from_feature_id'] as String];
    final toModelId = modelIdByRowId[row['to_feature_id'] as String];
    if (fromModelId == null || toModelId == null) {
      continue; // References only the features loaded above -- stay defensive.
    }
    references.add(
      NarrateFeatureReference(
        fromFeatureId: fromModelId,
        toFeatureId: toModelId,
        viaSymbol: row['via_symbol'] as String,
        reason: row['reason'] as String,
        confirmed: row['confirmed'] as bool? ?? false,
      ),
    );
  }

  return NarratePrResult(
    hook: hook,
    overallSummary: overallSummary,
    entryPointSectionId: entryPointSectionId,
    features: featureRows.map((row) {
      final rowId = row['id'] as String;
      return NarrateFeature(
        id: row['model_feature_id'] as String,
        title: row['title'] as String,
        before: row['before_text'] as String,
        after: row['after_text'] as String,
        why: row['why'] as String,
        sectionIds: sectionIdsByFeatureRowId[rowId] ?? const [],
        risk: _riskFromDb(row['risk'] as String?),
      );
    }).toList(),
    references: references,
  );
}

/// Replaces whatever narrative (if any) is cached for [pullRequestId] with
/// [result] -- deleting first, rather than upserting, since a recompute
/// can produce a different number of features than the narrative it
/// replaces (same reasoning as `savePrSplit`).
Future<void> savePrNarrative({
  required String pullRequestId,
  required NarratePrResult result,
}) async {
  await supabase
      .from('pr_narratives')
      .delete()
      .eq('pull_request_id', pullRequestId);

  final narrativeRow = await supabase
      .from('pr_narratives')
      .insert({
        'pull_request_id': pullRequestId,
        'hook': result.hook,
        'overall_summary': result.overallSummary,
        'entry_point_section_id': result.entryPointSectionId,
      })
      .select()
      .single();
  final narrativeId = narrativeRow['id'] as String;

  if (result.features.isEmpty) return;

  final featureRows = await supabase.from('pr_narrative_features').insert([
    for (var i = 0; i < result.features.length; i++)
      {
        'pr_narrative_id': narrativeId,
        'model_feature_id': result.features[i].id,
        'position': i,
        'title': result.features[i].title,
        'before_text': result.features[i].before,
        'after_text': result.features[i].after,
        'why': result.features[i].why,
        'risk': _riskDbValue(result.features[i].risk),
      },
  ]).select();

  final featureRowIdByModelId = {
    for (final row in featureRows)
      row['model_feature_id'] as String: row['id'] as String,
  };

  final sectionRows = <Map<String, Object?>>[];
  for (final feature in result.features) {
    final featureRowId = featureRowIdByModelId[feature.id];
    if (featureRowId == null) continue;
    for (final sectionId in feature.sectionIds) {
      sectionRows.add({
        'pr_narrative_feature_id': featureRowId,
        'section_id': sectionId,
      });
    }
  }
  if (sectionRows.isNotEmpty) {
    await supabase.from('pr_narrative_feature_sections').insert(sectionRows);
  }

  final referenceRows = <Map<String, Object?>>[];
  for (final reference in result.references) {
    final fromRowId = featureRowIdByModelId[reference.fromFeatureId];
    final toRowId = featureRowIdByModelId[reference.toFeatureId];
    if (fromRowId == null || toRowId == null) {
      continue; // Dangling reference to an id the model didn't actually use -- skip rather than fail the whole save.
    }
    referenceRows.add({
      'from_feature_id': fromRowId,
      'to_feature_id': toRowId,
      'via_symbol': reference.viaSymbol,
      'reason': reference.reason,
      'confirmed': reference.confirmed,
    });
  }
  if (referenceRows.isNotEmpty) {
    await supabase.from('pr_narrative_references').insert(referenceRows);
  }
}

FeatureRisk? _riskFromDb(String? value) => switch (value) {
  'low' => FeatureRisk.low,
  'medium' => FeatureRisk.medium,
  'high' => FeatureRisk.high,
  _ => null,
};

String? _riskDbValue(FeatureRisk? risk) => switch (risk) {
  FeatureRisk.low => 'low',
  FeatureRisk.medium => 'medium',
  FeatureRisk.high => 'high',
  null => null,
};
