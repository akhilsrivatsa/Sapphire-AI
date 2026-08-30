import 'dart:convert';

/// One prompt a person typed into a Claude Code session, in the order it
/// was sent.
class TranscriptPrompt {
  final int index;
  final DateTime timestamp;
  final String text;

  TranscriptPrompt({required this.index, required this.timestamp, required this.text});
}

/// One file edit the assistant made (an `Edit` or `Write` tool call),
/// with the prompt that was active when it happened and whatever
/// reasoning text the assistant had most recently written.
class TranscriptEdit {
  final String filePath;
  final DateTime timestamp;

  /// The exact resulting text for the edited region -- for `Write`, the
  /// whole file; for `Edit`, just the replacement text (not the whole
  /// file, since `Edit` only ever replaces one exact snippet).
  final String resultingText;

  final TranscriptPrompt prompt;
  final String? reasoning;

  TranscriptEdit({
    required this.filePath,
    required this.timestamp,
    required this.resultingText,
    required this.prompt,
    required this.reasoning,
  });
}

/// A parsed Claude Code session: every prompt sent, and every file edit
/// made, each edit tagged with the prompt and reasoning active at the
/// time.
class ParsedSession {
  final List<TranscriptPrompt> prompts;
  final List<TranscriptEdit> edits;

  ParsedSession({required this.prompts, required this.edits});

  /// Every edit for one file, in the order they happened.
  List<TranscriptEdit> editsForFile(String filePath) =>
      edits.where((e) => e.filePath == filePath).toList();

  /// Every distinct file touched by at least one edit.
  Set<String> get touchedFiles => edits.map((e) => e.filePath).toSet();
}

/// Reads a Claude Code `.jsonl` session transcript and extracts every
/// prompt and every file edit from it.
///
/// Claude Code logs each content block (a text explanation, a tool call,
/// a prompt) as its own line rather than nesting everything under one
/// "turn" -- so this walks the file in chronological order, keeping
/// track of "the most recent prompt" and "the most recent reasoning
/// text," and tags each edit with whatever those were at the moment the
/// edit happened. That's a simplification (it doesn't reconstruct Claude
/// Code's exact internal turn structure), but it's an honest one: the
/// prompt and reasoning attached to an edit are genuinely the ones that
/// were active right before it, not invented.
ParsedSession parseSessionTranscript(String jsonlContent) {
  // Collect every user/assistant line with a timestamp, then sort --
  // JSONL lines are expected to already be in order, but sorting makes
  // this robust to a transcript that was merged/reordered.
  final entries = <MapEntry<DateTime, Map<String, dynamic>>>[];
  for (final line in const LineSplitter().convert(jsonlContent)) {
    if (line.trim().isEmpty) continue;
    final Map<String, dynamic> entry;
    try {
      entry = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      continue; // a malformed line shouldn't stop the whole capture
    }
    final timestampRaw = entry['timestamp'];
    if (timestampRaw is! String) continue;
    final timestamp = DateTime.tryParse(timestampRaw);
    if (timestamp == null) continue;
    entries.add(MapEntry(timestamp, entry));
  }
  entries.sort((a, b) => a.key.compareTo(b.key));

  final prompts = <TranscriptPrompt>[];
  final edits = <TranscriptEdit>[];
  TranscriptPrompt? currentPrompt;
  String? currentReasoning;

  for (final item in entries) {
    final timestamp = item.key;
    final entry = item.value;
    final type = entry['type'];
    final content = (entry['message'] as Map<String, dynamic>?)?['content'];

    if (type == 'user') {
      final promptText = _extractPlainText(content);
      if (promptText == null) continue; // a tool result, not a real prompt
      currentPrompt = TranscriptPrompt(index: prompts.length, timestamp: timestamp, text: promptText);
      prompts.add(currentPrompt);
      currentReasoning = null; // reasoning from before this prompt no longer applies
      continue;
    }

    if (type != 'assistant' || content is! List) continue;
    for (final block in content) {
      if (block is! Map<String, dynamic>) continue;
      switch (block['type']) {
        case 'text':
          final text = block['text'];
          if (text is String && text.trim().isNotEmpty) currentReasoning = text.trim();
        case 'tool_use':
          final edit = _editFromToolUse(block, timestamp, currentPrompt, currentReasoning);
          if (edit != null) edits.add(edit);
      }
    }
  }

  return ParsedSession(prompts: prompts, edits: edits);
}

/// Pulls the plain-text prompt out of a user message's content, or null
/// if this message is actually a tool result (which is also logged with
/// `type: "user"` in Claude Code's transcript format, not a real prompt).
String? _extractPlainText(Object? content) {
  if (content is String) return content.trim().isEmpty ? null : content.trim();
  if (content is! List) return null;

  final textParts = <String>[];
  for (final block in content) {
    if (block is Map<String, dynamic> && block['type'] == 'text') {
      final text = block['text'];
      if (text is String) textParts.add(text);
    }
  }
  if (textParts.isEmpty) return null; // only tool_result blocks present
  final joined = textParts.join('\n').trim();
  return joined.isEmpty ? null : joined;
}

TranscriptEdit? _editFromToolUse(
  Map<String, dynamic> block,
  DateTime timestamp,
  TranscriptPrompt? currentPrompt,
  String? reasoning,
) {
  if (currentPrompt == null) return null; // an edit with no known prompt isn't useful to report
  final name = block['name'];
  final input = block['input'];
  if (input is! Map<String, dynamic>) return null;

  final filePath = input['file_path'];
  if (filePath is! String) return null;

  final String? resultingText;
  if (name == 'Edit') {
    resultingText = input['new_string'] as String?;
  } else if (name == 'Write') {
    resultingText = input['content'] as String?;
  } else {
    return null; // not a file-editing tool call
  }
  if (resultingText == null) return null;

  return TranscriptEdit(
    filePath: filePath,
    timestamp: timestamp,
    resultingText: resultingText,
    prompt: currentPrompt,
    reasoning: reasoning,
  );
}
