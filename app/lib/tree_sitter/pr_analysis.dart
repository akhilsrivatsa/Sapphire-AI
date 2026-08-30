import '../adapters/code_host.dart';
import '../models.dart';
import 'code_analysis.dart';
import 'language_registry.dart';
import 'tree_sitter.dart';

/// Per-section results of tree-sitter analysis: what kind of code this
/// section touches, and which other sections in the same PR plausibly
/// relate to it (e.g. a function's definition and a call site that uses
/// it, both changed in this PR).
class SectionCodeContext {
  final String? kind;
  final Set<String> relatedStableIds;

  SectionCodeContext({this.kind, Set<String>? relatedStableIds})
    : relatedStableIds = relatedStableIds ?? {};
}

/// Runs tree-sitter analysis over every changed file that has both a
/// known language and a fetchable raw-content URL, and returns
/// classification + within-diff relationship data keyed by each chunk's
/// stable id.
///
/// Best-effort throughout: a file with no grammar, a failed fetch, or a
/// parse error just gets skipped -- this is a labeling/ordering aid, not
/// something the rest of the review flow depends on, so one bad file
/// should never block loading the PR.
Future<Map<String, SectionCodeContext>> analyzeChangedFiles(
  List<ChangedFile> files,
  Map<String, List<DiffChunk>> chunksByFilePath,
) async {
  final results = <String, SectionCodeContext>{};

  // Definition name -> stable ids of every chunk found to define that
  // name, across the whole PR (not just one file) -- a rename/refactor PR
  // often touches a definition in one file and call sites in another.
  final stableIdsByDefinedName = <String, Set<String>>{};
  final diffTextByStableId = <String, String>{};

  for (final file in files) {
    final chunks = chunksByFilePath[file.path];
    if (chunks == null || chunks.isEmpty) continue;
    for (final chunk in chunks) {
      diffTextByStableId[chunk.stableId] = chunk.diffText;
    }

    final grammarUrl = grammarUrlForFile(file.path);
    if (grammarUrl == null) continue;

    List<CodeDefinition> definitions;
    try {
      final sourceText = await resolveRawContent(file);
      if (sourceText == null) continue;
      final language = await TreeSitterLanguage.load(grammarUrl);
      final root = language.parse(sourceText);
      if (root == null) continue;
      definitions = findDefinitions(root);
    } catch (_) {
      continue; // best-effort -- see doc comment above
    }

    for (final chunk in chunks) {
      final midLine = ((chunk.startLine + chunk.endLine) / 2).round();
      final candidate = enclosingDefinition(definitions, midLine);
      // A definition only really describes this chunk if it contains the
      // chunk's *whole* range, not just its midpoint -- otherwise a chunk
      // that's actually a whole new file with several functions in it
      // (one big hunk, common for newly added files) would get labeled
      // as whatever single function happens to sit at the midpoint, and
      // a "Functions only" filter would then show that entire file's
      // diff, not just a function. Better to leave it unclassified than
      // mislabel a chunk that's bigger than any one definition.
      final enclosing = candidate != null && candidate.startLine <= chunk.startLine && candidate.endLine >= chunk.endLine
          ? candidate
          : null;
      results[chunk.stableId] = SectionCodeContext(kind: enclosing?.kind);
      if (enclosing != null) {
        stableIdsByDefinedName.putIfAbsent(enclosing.name, () => {}).add(chunk.stableId);
      }
    }
  }

  // Second pass: for every defined name, find every other chunk (in any
  // file) whose diff text mentions it, and link them both ways.
  for (final entry in stableIdsByDefinedName.entries) {
    final name = entry.key;
    final definingStableIds = entry.value;
    for (final otherEntry in diffTextByStableId.entries) {
      final otherStableId = otherEntry.key;
      if (definingStableIds.contains(otherStableId)) continue;
      if (!plausiblyReferences(otherEntry.value, name)) continue;
      for (final definingStableId in definingStableIds) {
        results.putIfAbsent(definingStableId, () => SectionCodeContext()).relatedStableIds.add(otherStableId);
        results.putIfAbsent(otherStableId, () => SectionCodeContext()).relatedStableIds.add(definingStableId);
      }
    }
  }

  return results;
}
