import 'models.dart';

/// Well-known dependency-lockfile filenames, across common ecosystems --
/// excluded from classification entirely. These aren't reviewable source
/// code (no meaningful functions/classes/variables/branches/loops to
/// badge, no useful "may relate to" links), and they can be enormous
/// relative to real source files: a single real `package-lock.json`
/// blew a real `classify-pr` request past Groq's free-tier per-request
/// token budget on its own, found live against a real PR, even after
/// the file-content budget itself was already capped.
const _lockfileNames = {
  'package-lock.json',
  'npm-shrinkwrap.json',
  'yarn.lock',
  'pnpm-lock.yaml',
  'Gemfile.lock',
  'Cargo.lock',
  'poetry.lock',
  'Pipfile.lock',
  'composer.lock',
  'go.sum',
  'mix.lock',
};

/// Whether [filePath] is a well-known dependency lockfile, matched by
/// its exact basename (case-sensitive, matching how these files are
/// conventionally named) -- not something worth spending classification
/// budget on.
bool isLockfile(String filePath) {
  final slash = filePath.lastIndexOf('/');
  final name = slash == -1 ? filePath : filePath.substring(slash + 1);
  return _lockfileNames.contains(name);
}

/// Per-section results of structural classification: what kind of code
/// this section touches, and which other sections in the same PR plausibly
/// relate to it (e.g. a changed function and a call site that uses it,
/// both touched by the same PR).
class SectionCodeContext {
  final String? kind;
  final Set<String> relatedStableIds;

  SectionCodeContext({this.kind, Set<String>? relatedStableIds})
    : relatedStableIds = relatedStableIds ?? {};
}

/// The pure, network-free half of classification: turns `classify-pr`'s
/// already-decoded JSON response into classification + relationship data
/// keyed by stable id. Kept free of any Supabase/browser import so it can
/// be unit tested against a fixture response, the same way the old
/// tree-sitter version's classification logic was tested, without needing
/// a real network call.
///
/// Two-pass approach: first match each diff chunk to the definition whose
/// *entire* range contains it (not just its midpoint -- otherwise a
/// whole-new-file chunk gets mislabeled as whichever definition happens to
/// sit in the middle), then link every real reference site back to
/// whichever chunk(s) defined that name.
Map<String, SectionCodeContext> mapClassificationResponse(
  Map<String, dynamic> data,
  Map<String, List<DiffChunk>> chunksByFilePath,
) {
  final results = <String, SectionCodeContext>{};
  final responseFiles =
      (data['files'] as List?)?.cast<Map<String, dynamic>>() ?? const [];

  // Definition name -> stable ids of every chunk found to define that
  // name, across the whole PR (not just one file) -- a rename/refactor PR
  // often touches a definition in one file and call sites in another.
  final stableIdsByDefinedName = <String, Set<String>>{};

  for (final fileEntry in responseFiles) {
    final path = fileEntry['path'] as String?;
    final chunks = path == null ? null : chunksByFilePath[path];
    if (chunks == null || chunks.isEmpty) continue;

    final definitions =
        (fileEntry['definitions'] as List?)?.cast<Map<String, dynamic>>() ??
        const [];
    for (final chunk in chunks) {
      // Prefer the *smallest* definition that contains this chunk, not
      // just the first one in list order -- definitions nest (a method
      // inside a class inside a file), and without this a chunk deep
      // inside a small method would get labeled with whatever broad
      // definition happens to come first in Gemini's response (often the
      // enclosing class), instead of the specific method that actually
      // describes it.
      Map<String, dynamic>? enclosing;
      for (final definition in definitions) {
        final startLine = definition['startLine'] as int?;
        final endLine = definition['endLine'] as int?;
        if (startLine == null || endLine == null) continue;
        if (startLine > chunk.startLine || endLine < chunk.endLine) continue;
        final currentSpan = endLine - startLine;
        final enclosingStart = enclosing?['startLine'] as int?;
        final enclosingEnd = enclosing?['endLine'] as int?;
        final enclosingSpan = enclosingStart == null || enclosingEnd == null
            ? null
            : enclosingEnd - enclosingStart;
        if (enclosingSpan == null || currentSpan < enclosingSpan) {
          enclosing = definition;
        }
      }
      results[chunk.stableId] = SectionCodeContext(
        kind: enclosing?['kind'] as String?,
      );
      final name = enclosing?['name'] as String?;
      if (enclosing != null && name != null) {
        stableIdsByDefinedName
            .putIfAbsent(name, () => {})
            .add(chunk.stableId);
      }
    }
  }

  // Second pass: for every real reference site found anywhere in the PR,
  // if its name matches a definition changed in this PR, link the chunk
  // the reference itself falls inside to every chunk that defines that
  // name.
  for (final fileEntry in responseFiles) {
    final path = fileEntry['path'] as String?;
    final chunks = path == null ? null : chunksByFilePath[path];
    if (chunks == null || chunks.isEmpty) continue;

    final references =
        (fileEntry['references'] as List?)?.cast<Map<String, dynamic>>() ??
        const [];
    for (final reference in references) {
      final name = reference['name'] as String?;
      final line = reference['line'] as int?;
      if (name == null || line == null) continue;
      final definingStableIds = stableIdsByDefinedName[name];
      if (definingStableIds == null || definingStableIds.isEmpty) continue;

      DiffChunk? referenceChunk;
      for (final chunk in chunks) {
        if (chunk.startLine <= line && chunk.endLine >= line) {
          referenceChunk = chunk;
          break;
        }
      }
      if (referenceChunk == null) continue;
      final referenceStableId = referenceChunk.stableId;
      if (definingStableIds.contains(referenceStableId)) {
        continue; // referencing itself
      }

      for (final definingStableId in definingStableIds) {
        results
            .putIfAbsent(definingStableId, () => SectionCodeContext())
            .relatedStableIds
            .add(referenceStableId);
        results
            .putIfAbsent(referenceStableId, () => SectionCodeContext())
            .relatedStableIds
            .add(definingStableId);
      }
    }
  }

  return results;
}
