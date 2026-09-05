import 'pr_split_contract.dart';
import 'supabase_client.dart';

/// Loads a previously-computed PR split from Supabase (`pr_splits` and its
/// two child tables), if one exists -- null means no reviewer has split
/// this PR yet, not that splitting failed.
Future<PrSplitResult?> loadPrSplit(String pullRequestId) async {
  final splitRows = await supabase
      .from('pr_splits')
      .select()
      .eq('pull_request_id', pullRequestId)
      .limit(1);
  if (splitRows.isEmpty) return null;
  final splitId = splitRows.first['id'] as String;
  final overallSummary = splitRows.first['overall_summary'] as String? ?? '';

  final groupRows = await supabase
      .from('pr_split_groups')
      .select()
      .eq('pr_split_id', splitId)
      .order('position');
  if (groupRows.isEmpty) {
    return PrSplitResult(overallSummary: overallSummary, groups: const []);
  }

  final groupIds = groupRows.map((row) => row['id'] as String).toList();
  final fileRows = await supabase
      .from('pr_split_group_files')
      .select()
      .inFilter('pr_split_group_id', groupIds);
  final filePathsByGroupId = <String, List<String>>{};
  for (final row in fileRows) {
    filePathsByGroupId
        .putIfAbsent(row['pr_split_group_id'] as String, () => [])
        .add(row['file_path'] as String);
  }

  return PrSplitResult(
    overallSummary: overallSummary,
    groups: groupRows
        .map(
          (row) => PrSplitGroup(
            title: row['title'] as String,
            summary: row['summary'] as String,
            filePaths: filePathsByGroupId[row['id'] as String] ?? [],
          ),
        )
        .toList(),
  );
}

/// Replaces whatever split (if any) is cached for [pullRequestId] with
/// [result] -- deleting first, rather than upserting, since a recompute
/// can produce a different number of groups than the split it replaces.
Future<void> savePrSplit({
  required String pullRequestId,
  required PrSplitResult result,
}) async {
  await supabase
      .from('pr_splits')
      .delete()
      .eq('pull_request_id', pullRequestId);

  final splitRow = await supabase
      .from('pr_splits')
      .insert({
        'pull_request_id': pullRequestId,
        'overall_summary': result.overallSummary,
      })
      .select()
      .single();
  final splitId = splitRow['id'] as String;

  if (result.groups.isEmpty) return;

  final groupRows = await supabase
      .from('pr_split_groups')
      .insert(
        [
          for (var i = 0; i < result.groups.length; i++)
            {
              'pr_split_id': splitId,
              'position': i,
              'title': result.groups[i].title,
              'summary': result.groups[i].summary,
            },
        ],
      )
      .select()
      .order('position');

  final fileRows = <Map<String, Object?>>[];
  for (var i = 0; i < result.groups.length; i++) {
    final groupId = groupRows[i]['id'] as String;
    for (final filePath in result.groups[i].filePaths) {
      fileRows.add({'pr_split_group_id': groupId, 'file_path': filePath});
    }
  }
  if (fileRows.isNotEmpty) {
    await supabase.from('pr_split_group_files').insert(fileRows);
  }
}
