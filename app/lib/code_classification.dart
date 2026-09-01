import 'adapters/code_host.dart';
import 'code_classification_contract.dart';
import 'models.dart';
import 'supabase_client.dart';

export 'code_classification_contract.dart';

/// Sends every changed file's real content to the LLM (via the
/// `classify-pr` Edge Function) and returns classification + within-diff
/// relationship data keyed by each chunk's stable id.
///
/// This is the eager, runs-on-load half of code understanding -- it's
/// what powers the code-kind filter and "may relate to" links, replacing
/// the tree-sitter version removed 2026-08-31 (see
/// docs/changes/0021-remove-tree-sitter.md for why). See
/// [mapClassificationResponse] for the actual matching logic.
///
/// Dependency lockfiles ([isLockfile]) are skipped entirely -- not
/// reviewable source code, and can be large enough to blow a single
/// provider's per-request token budget on their own (found live against
/// a real PR with a multi-megabyte `package-lock.json`).
///
/// Best-effort throughout: a file with no fetchable content, a request
/// failure, or a response the model couldn't produce just gets skipped --
/// this is a labeling/ordering aid, not something the rest of the review
/// flow depends on, so a failure here should never block loading the PR.
Future<Map<String, SectionCodeContext>> analyzeChangedFiles(
  List<ChangedFile> files,
  Map<String, List<DiffChunk>> chunksByFilePath,
) async {
  final requestFiles = <Map<String, String>>[];
  for (final file in files) {
    if (isLockfile(file.path)) continue;
    final chunks = chunksByFilePath[file.path];
    if (chunks == null || chunks.isEmpty) continue;
    final content = await resolveRawContent(file);
    if (content == null) continue;
    requestFiles.add({'path': file.path, 'content': content});
  }
  if (requestFiles.isEmpty) return {};

  final Map<String, dynamic> data;
  try {
    final response = await supabase.functions.invoke(
      'classify-pr',
      body: {'files': requestFiles},
    );
    data = response.data as Map<String, dynamic>;
  } catch (_) {
    return {}; // best-effort -- see doc comment above
  }

  return mapClassificationResponse(data, chunksByFilePath);
}
