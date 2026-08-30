import 'dart:convert';

import 'adapters/code_host.dart';
import 'agent_context.dart';
import 'models.dart';

/// Repository-owned sidecar containing captured agent context for a PR.
const agentContextManifestPath = '.diffstate/agent-context.json';

/// Fetches and parses agent context when the PR includes a manifest sidecar.
Future<Map<String, AgentContext>> loadAgentContextManifest(
  List<ChangedFile> files,
  Map<String, List<DiffChunk>> chunksByFilePath,
) async {
  final manifestFiles = files.where(
    (file) => file.path == agentContextManifestPath,
  );
  if (manifestFiles.isEmpty) return {};

  final manifestFile = manifestFiles.first;
  final rawContentUrl = manifestFile.rawContentUrl;
  final source = rawContentUrl != null
      ? await fetchRawContent(rawContentUrl)
      : materializeAddedFileFromPatch(manifestFile.diffText);
  return parseAgentContextManifest(source, chunksByFilePath);
}

/// Reconstructs a complete newly added file from GitHub's unified diff.
///
/// Private-PR file metadata currently arrives through the GitHub App without
/// a raw-content URL. A new manifest is still complete in its patch, so it can
/// be read without expanding the backend contract. Modified, deleted, or
/// truncated patches are rejected because they are not authoritative content.
String materializeAddedFileFromPatch(String? patch) {
  if (patch == null || patch.isEmpty) {
    throw const FormatException(
      'Agent context manifest content is unavailable for this PR.',
    );
  }

  final lines = const LineSplitter().convert(patch);
  if (lines.isEmpty ||
      !RegExp(r'^@@ -0,0 \+1(?:,\d+)? @@').hasMatch(lines.first)) {
    throw const FormatException(
      'Agent context manifest must be fetched as full file content.',
    );
  }

  final content = <String>[];
  for (final line in lines.skip(1)) {
    if (line.startsWith('@@') || line.startsWith('-') || line.startsWith(' ')) {
      throw const FormatException(
        'Agent context manifest patch is incomplete or not newly added.',
      );
    }
    if (line == r'\ No newline at end of file') continue;
    if (!line.startsWith('+')) {
      throw const FormatException('Invalid agent context manifest patch.');
    }
    content.add(line.substring(1));
  }

  return content.join('\n');
}

/// Parses manifest entries and keys each context by its matching diff chunk.
Map<String, AgentContext> parseAgentContextManifest(
  String source,
  Map<String, List<DiffChunk>> chunksByFilePath,
) {
  final root = _asMap(jsonDecode(source), 'manifest');
  if (_requiredInt(root, 'version') != 1) {
    throw const FormatException('Unsupported agent context manifest version.');
  }

  final result = <String, AgentContext>{};
  for (final rawEntry in _requiredList(root, 'sections')) {
    final entry = _asMap(rawEntry, 'section');
    final filePath = _requiredString(entry, 'filePath');
    final startLine = _optionalInt(entry, 'startLine');
    final chunk = matchDiffChunk(filePath, startLine, chunksByFilePath);
    result[chunk.stableId] = _parseContext(entry);
  }
  return result;
}

/// Finds the diff chunk one captured-context entry belongs to, given the
/// file it's for and (when a file has more than one changed section) the
/// line it starts at. Shared by every source of agent context (the git
/// sidecar manifest, and Supabase-backed storage) so "which section does
/// this belong to" means exactly the same thing regardless of where the
/// data came from.
DiffChunk matchDiffChunk(
  String filePath,
  int? startLine,
  Map<String, List<DiffChunk>> chunksByFilePath,
) {
  final chunks = chunksByFilePath[filePath] ?? const <DiffChunk>[];
  if (chunks.isEmpty) {
    throw FormatException('No changed section found for $filePath.');
  }

  if (startLine == null) {
    if (chunks.length != 1) {
      throw FormatException(
        '$filePath has multiple diff sections; startLine is required.',
      );
    }
    return chunks.single;
  }

  return chunks.firstWhere(
    (candidate) =>
        candidate.startLine <= startLine && candidate.endLine >= startLine,
    orElse: () => throw FormatException(
      'No changed section in $filePath contains line $startLine.',
    ),
  );
}

AgentContext _parseContext(Map<String, dynamic> entry) {
  final provenance = switch (_requiredString(entry, 'provenance')) {
    'agent' => CodeProvenance.agentGenerated,
    'human' => CodeProvenance.humanEdited,
    'mixed' => CodeProvenance.mixed,
    final value => throw FormatException('Unknown provenance: $value.'),
  };
  final activities = _requiredList(entry, 'activities').map((rawActivity) {
    final activity = _asMap(rawActivity, 'activity');
    final kind = switch (_requiredString(activity, 'kind')) {
      'prompt' => AgentActivityKind.prompt,
      'plan' => AgentActivityKind.plan,
      'tool' => AgentActivityKind.tool,
      'decision' => AgentActivityKind.decision,
      'edit' => AgentActivityKind.edit,
      'check' => AgentActivityKind.check,
      final value => throw FormatException('Unknown activity kind: $value.'),
    };
    return AgentActivity(
      kind: kind,
      title: _requiredString(activity, 'title'),
      detail: _requiredString(activity, 'detail'),
      timeLabel: _requiredString(activity, 'timeLabel'),
      command: _optionalString(activity, 'command'),
    );
  }).toList();
  final evidence = _requiredList(entry, 'evidence').map((rawEvidence) {
    final item = _asMap(rawEvidence, 'evidence');
    return AgentEvidence(
      label: _requiredString(item, 'label'),
      detail: _requiredString(item, 'detail'),
      filePath: _requiredString(item, 'filePath'),
      locationLabel: _requiredString(item, 'locationLabel'),
    );
  }).toList();

  return AgentContext(
    agentName: _requiredString(entry, 'agentName'),
    modelName: _requiredString(entry, 'modelName'),
    capturedAtLabel: _requiredString(entry, 'capturedAtLabel'),
    promptVersion: _requiredInt(entry, 'promptVersion'),
    prompt: _requiredString(entry, 'prompt'),
    reasoningSummary: _requiredString(entry, 'reasoningSummary'),
    outcomeSummary: _requiredString(entry, 'outcomeSummary'),
    confidenceLabel: _requiredString(entry, 'confidenceLabel'),
    provenance: provenance,
    disagreementDetected: entry['disagreementDetected'] == true,
    disagreementSummary: _optionalString(entry, 'disagreementSummary'),
    activities: activities,
    evidence: evidence,
  );
}

Map<String, dynamic> _asMap(Object? value, String label) {
  if (value is Map<String, dynamic>) return value;
  throw FormatException('$label must be a JSON object.');
}

List<dynamic> _requiredList(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is List<dynamic>) return value;
  throw FormatException('$key must be a JSON array.');
}

String _requiredString(Map<String, dynamic> map, String key) {
  final value = _optionalString(map, key);
  if (value != null) return value;
  throw FormatException('$key must be a non-empty string.');
}

String? _optionalString(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('$key must be a non-empty string.');
  }
  return value.trim();
}

int _requiredInt(Map<String, dynamic> map, String key) {
  final value = _optionalInt(map, key);
  if (value != null) return value;
  throw FormatException('$key must be an integer.');
}

int? _optionalInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is int) return value;
  throw FormatException('$key must be an integer.');
}
