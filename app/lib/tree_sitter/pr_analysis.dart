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

  // Real call/invocation-site references found per file, kept until
  // every file's definitions are known (a call in one file can reference
  // a definition changed in a different file).
  final referencesByFile = <String, List<CodeReference>>{};

  for (final file in files) {
    final chunks = chunksByFilePath[file.path];
    if (chunks == null || chunks.isEmpty) continue;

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
      referencesByFile[file.path] = findCallReferences(root);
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
        stableIdsByDefinedName
            .putIfAbsent(enclosing.name, () => {})
            .add(chunk.stableId);
      }
    }
  }

  // Second pass: for every real call/reference site found anywhere in
  // the PR, if its name matches a definition changed in this PR, link
  // the chunk the reference itself falls inside to every chunk that
  // defines that name.
  for (final fileEntry in referencesByFile.entries) {
    final chunks = chunksByFilePath[fileEntry.key] ?? const <DiffChunk>[];
    for (final reference in fileEntry.value) {
      final definingStableIds = stableIdsByDefinedName[reference.name];
      if (definingStableIds == null || definingStableIds.isEmpty) continue;

      DiffChunk? referenceChunk;
      for (final chunk in chunks) {
        if (chunk.startLine <= reference.line && chunk.endLine >= reference.line) {
          referenceChunk = chunk;
          break;
        }
      }
      if (referenceChunk == null) continue;
      final referenceStableId = referenceChunk.stableId;
      if (definingStableIds.contains(referenceStableId)) continue; // referencing itself

      for (final definingStableId in definingStableIds) {
        results.putIfAbsent(definingStableId, () => SectionCodeContext()).relatedStableIds.add(referenceStableId);
        results.putIfAbsent(referenceStableId, () => SectionCodeContext()).relatedStableIds.add(definingStableId);
      }
    }
  }

  return results;
}
