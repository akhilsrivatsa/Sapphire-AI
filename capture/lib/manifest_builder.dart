import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'session_transcript.dart';

/// Builds the `.diffstate/agent-context.json` manifest content for one PR,
/// from a parsed session and the actual current state of the repo on
/// disk.
///
/// Deliberately conservative about what it reports:
/// - Only files the AI actually edited get an entry -- a file this tool
///   has no data about is left alone, not guessed at.
/// - Provenance is a real text comparison (does the AI's last edit for
///   this file still appear verbatim in the current file?), not a guess.
/// - `confidenceLabel` and `evidence` are honest placeholders for now
///   ("Not independently verified" / empty) rather than fabricated --
///   see BACKEND.md and this package's README for what a smarter version
///   would need.
class ManifestBuildResult {
  final Map<String, dynamic> manifestJson;
  final List<String> skippedFiles;

  ManifestBuildResult({required this.manifestJson, required this.skippedFiles});
}

ManifestBuildResult buildManifest({
  required ParsedSession session,
  required String repoRoot,
  required Set<String> changedFilePaths,
}) {
  final sections = <Map<String, dynamic>>[];
  final skipped = <String>[];

  for (final absolutePath in session.touchedFiles) {
    final relativePath = p.relative(absolutePath, from: repoRoot).replaceAll(r'\', '/');
    if (!changedFilePaths.contains(relativePath)) continue; // not part of this PR

    final edits = session.editsForFile(absolutePath);
    if (edits.isEmpty) continue;

    final file = File(absolutePath);
    if (!file.existsSync()) {
      skipped.add('$relativePath (file no longer exists)');
      continue;
    }
    final currentContent = file.readAsStringSync();

    final lastEdit = edits.last;
    final matchesCurrentContent = currentContent.contains(lastEdit.resultingText);

    final distinctPrompts = edits.map((e) => e.prompt.index).toSet();
    final disagreementDetected = distinctPrompts.length > 1;

    sections.add({
      'filePath': relativePath,
      'provenance': matchesCurrentContent ? 'agent' : 'mixed',
      'agentName': 'Claude Code',
      'modelName': 'claude-sonnet-5',
      'capturedAtLabel': lastEdit.timestamp.toIso8601String(),
      'promptVersion': distinctPrompts.length,
      'prompt': edits.first.prompt.text,
      'reasoningSummary': _summarize(edits.first.reasoning) ?? 'No reasoning text was captured before this edit.',
      'outcomeSummary': _summarize(lastEdit.reasoning) ?? 'No reasoning text was captured after this edit.',
      'confidenceLabel': 'Not independently verified',
      'disagreementDetected': disagreementDetected,
      if (disagreementDetected)
        'disagreementSummary': 'This file was revisited across ${distinctPrompts.length} separate prompts.',
      'activities': _buildActivities(edits),
      'evidence': <Map<String, dynamic>>[],
    });
  }

  return ManifestBuildResult(
    manifestJson: {'version': 1, 'sections': sections},
    skippedFiles: skipped,
  );
}

List<Map<String, dynamic>> _buildActivities(List<TranscriptEdit> edits) {
  final activities = <Map<String, dynamic>>[];
  int? lastPromptIndex;
  for (final edit in edits) {
    if (edit.prompt.index != lastPromptIndex) {
      activities.add({
        'kind': 'prompt',
        'title': 'Prompt',
        'detail': _truncate(edit.prompt.text, 400),
        'timeLabel': edit.prompt.timestamp.toIso8601String(),
      });
      lastPromptIndex = edit.prompt.index;
    }
    activities.add({
      'kind': 'edit',
      'title': 'Edited file',
      'detail': _truncate(edit.resultingText, 400),
      'timeLabel': edit.timestamp.toIso8601String(),
    });
  }
  return activities;
}

String? _summarize(String? reasoning) {
  if (reasoning == null || reasoning.trim().isEmpty) return null;
  return _truncate(reasoning.trim(), 600);
}

String _truncate(String text, int maxLength) {
  if (text.length <= maxLength) return text;
  return '${text.substring(0, maxLength)}…';
}

/// Pretty-printed JSON, matching what a person would commit by hand.
String encodeManifest(Map<String, dynamic> manifestJson) =>
    const JsonEncoder.withIndent('  ').convert(manifestJson);
