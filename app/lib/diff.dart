import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'models.dart';

// Matches a diff chunk header, e.g. "@@ -14,7 +14,8 @@". Shared regardless
// of which platform the diff came from — unified diff format is a plain git
// concept, not something GitHub or GitLab invented, so this same regex
// works for either.
final _chunkHeader = RegExp(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@');

/// Takes the raw diff text for one file and breaks it into separate
/// `DiffChunk`s — one per contiguous block of changed lines.
///
/// [filePath] is the file this diff belongs to (used as part of the stable
/// id, so the same block of text in two different files doesn't collide).
/// [diffText] is the whole unified-diff string for that one file, e.g. what
/// GitHub's API returns as a file's "patch".
///
/// A file can have multiple separate chunks if it has changes in more than
/// one place — each chunk starts wherever a new "@@ ... @@" header appears.
List<DiffChunk> splitDiffIntoChunks(String filePath, String diffText) {
  final lines = diffText.split('\n');
  final chunks = <DiffChunk>[];

  // Lines collected for the chunk currently being built, plus where it
  // starts in the new version of the file. Reset every time a new "@@"
  // header line is seen.
  var currentLines = <String>[];
  String? currentHeader;
  var startLine = 0;
  var lineCount = 0;

  // Turns whatever's been collected so far into a finished DiffChunk and
  // adds it to the result list. Called every time a new chunk starts, and
  // once more at the very end for the last chunk.
  void finishCurrentChunk() {
    if (currentHeader == null) return; // nothing collected yet

    final changedLines = currentLines.skip(
      1,
    ); // everything except the "@@" header line itself
    final addedCount = changedLines.where((l) => l.startsWith('+')).length;
    final removedCount = changedLines.where((l) => l.startsWith('-')).length;
    final chunkText = currentLines.join('\n');

    chunks.add(
      DiffChunk(
        filePath: filePath,
        diffText: chunkText,
        startLine: startLine,
        endLine: startLine + (lineCount > 0 ? lineCount - 1 : 0),
        isSimple: _isTrivialChange(changedLines, addedCount, removedCount),
        stableId: _computeStableId(filePath, chunkText),
      ),
    );
  }

  for (final line in lines) {
    final headerMatch = _chunkHeader.firstMatch(line);
    if (headerMatch != null) {
      // A new chunk is starting — save the previous one (if any) and reset.
      finishCurrentChunk();
      currentHeader = line;
      currentLines = [line];
      startLine = int.parse(
        headerMatch.group(3)!,
      ); // start line in the new version of the file
      lineCount = headerMatch.group(4) != null
          ? int.parse(headerMatch.group(4)!)
          : 1;
    } else if (currentHeader != null) {
      currentLines.add(line);
    }
  }
  finishCurrentChunk(); // save the last chunk, since there's no "next header" to trigger it

  return chunks;
}

/// Decides whether a chunk is trivial enough to offer the one-click
/// "quick approve" button instead of the full review flow.
///
/// A chunk counts as trivial if it changes very few lines overall
/// ([maxLines] or fewer), or if every changed line is just a comment (so a
/// large comment-only edit still counts as trivial even past the line cap).
bool _isTrivialChange(
  Iterable<String> changedLines,
  int addedCount,
  int removedCount, {
  int maxLines = 3,
}) {
  if (addedCount + removedCount <= maxLines) return true;

  final addedOrRemovedText = changedLines
      .where((l) => l.startsWith('+') || l.startsWith('-'))
      .map(
        (l) => l.substring(1).trim(),
      ) // drop the leading +/- and surrounding whitespace
      .where((l) => l.isNotEmpty);

  return addedOrRemovedText.every(
    (l) => l.startsWith('//') || l.startsWith('*') || l.startsWith('#'),
  );
}

/// One real (non-removed, non-header) line from a diff chunk, numbered by
/// its actual position in the file's current (head) version, with the
/// leading unified-diff marker (`+`/` `) stripped from [text].
class NumberedDiffLine {
  final int line;
  final String text;

  const NumberedDiffLine({required this.line, required this.text});
}

/// Numbers every real line of [diffText] the same way `ReviewPage`'s
/// `_renderDiffLines` numbers them for its `data-line` attributes --
/// skipping the "@@ ... @@" header line and any removed (`-`) line, since
/// neither exists in the file's current version. Kept in sync with that
/// rendering logic on purpose: anything numbered here should always
/// correspond to a real, selectable element in the rendered diff.
List<NumberedDiffLine> numberedRealDiffLines(String diffText, int startLine) {
  final lines = diffText.split('\n');
  final result = <NumberedDiffLine>[];
  var lineNumber = startLine;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (i == 0) continue; // the "@@ ... @@" header line itself
    if (line.startsWith('-')) continue; // removed, doesn't exist in the file
    result.add(
      NumberedDiffLine(
        line: lineNumber,
        text: line.isNotEmpty ? line.substring(1) : line,
      ),
    );
    lineNumber++;
  }
  return result;
}

/// Matches a diff chunk header including its optional trailing context,
/// e.g. the "class Foo {" part of "@@ -14,7 +14,8 @@ class Foo {" -- most
/// unified-diff generators, GitHub included, add whatever significant
/// line precedes the hunk there when they can find one.
final _chunkHeaderWithContext = RegExp(
  r'^@@ -\d+(?:,\d+)? \+\d+(?:,\d+)? @@(.*)$',
);

/// Cheap, size-bounded stats about one file's change -- how many lines
/// were added/removed, and each hunk's trailing context line if the diff
/// included one. Deliberately doesn't need the file's full content, only
/// its diff text (already loaded for every changed file), so computing
/// this for every file in a PR costs nothing extra. Built for "split this
/// PR" (`split-pr`), which needs some real signal about what changed
/// without ever sending full file content -- sending whole files is
/// exactly what caused the token-budget failures documented in
/// `BACKEND.md` for the earlier, retired `classify-pr`.
class FileChangeStats {
  final int additions;
  final int deletions;
  final List<String> hunkContexts;

  const FileChangeStats({
    required this.additions,
    required this.deletions,
    required this.hunkContexts,
  });
}

/// Summarizes [diffText] into [FileChangeStats]. `null`/empty input
/// (e.g. a binary file with no diff text) summarizes to all zeros.
FileChangeStats summarizeDiff(String? diffText) {
  if (diffText == null || diffText.isEmpty) {
    return const FileChangeStats(
      additions: 0,
      deletions: 0,
      hunkContexts: [],
    );
  }

  var additions = 0;
  var deletions = 0;
  final hunkContexts = <String>[];
  for (final line in diffText.split('\n')) {
    final headerMatch = _chunkHeaderWithContext.firstMatch(line);
    if (headerMatch != null) {
      final context = headerMatch.group(1)?.trim() ?? '';
      if (context.isNotEmpty) hunkContexts.add(context);
      continue;
    }
    if (line.startsWith('+')) additions++;
    if (line.startsWith('-')) deletions++;
  }

  return FileChangeStats(
    additions: additions,
    deletions: deletions,
    hunkContexts: hunkContexts,
  );
}

/// Computes a stable id for a chunk, so the same chunk of code has the same
/// id every time the page is reloaded — but a *different* id if that chunk
/// is edited later, so an edited chunk is treated as new and unreviewed
/// rather than silently keeping an old decision made about different code.
///
/// Works by hashing the file path plus the chunk's text (with trailing
/// whitespace on each line ignored, so invisible whitespace-only
/// differences don't change the id).
String _computeStableId(String filePath, String diffText) {
  final normalizedText = diffText
      .split('\n')
      .map((l) => l.trimRight())
      .join('\n');
  final bytesToHash = utf8.encode('$filePath\n$normalizedText');
  return sha256.convert(bytesToHash).toString();
}
