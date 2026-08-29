import 'dart:convert';

import 'package:diffstate/adapters/code_host.dart';
import 'package:diffstate/agent_context.dart';
import 'package:diffstate/agent_context_manifest.dart';
import 'package:diffstate/models.dart';
import 'package:test/test.dart';

void main() {
  final chunk = DiffChunk(
    filePath: 'app/lib/greeting.dart',
    diffText: '@@ -0,0 +1,5 @@\n+String greet() => "Hello";',
    startLine: 1,
    endLine: 5,
    isSimple: false,
    stableId: 'greeting-section',
  );

  test('maps a manifest entry to its real diff section', () {
    final contexts = parseAgentContextManifest(
      jsonEncode({
        'version': 1,
        'sections': [_entry(filePath: chunk.filePath, startLine: 1)],
      }),
      {
        chunk.filePath: [chunk],
      },
    );

    final context = contexts['greeting-section']!;
    expect(context.agentName, 'Codex');
    expect(context.provenance, CodeProvenance.mixed);
    expect(context.activities.single.kind, AgentActivityKind.tool);
    expect(context.evidence.single.filePath, 'app/lib/greeting.dart');
  });

  test('uses the only chunk when startLine is omitted', () {
    final contexts = parseAgentContextManifest(
      jsonEncode({
        'version': 1,
        'sections': [_entry(filePath: chunk.filePath)],
      }),
      {
        chunk.filePath: [chunk],
      },
    );

    expect(contexts, contains('greeting-section'));
  });

  test('requires startLine when a file has multiple chunks', () {
    final secondChunk = DiffChunk(
      filePath: chunk.filePath,
      diffText: '@@ -10,0 +10,1 @@\n+// another change',
      startLine: 10,
      endLine: 10,
      isSimple: true,
      stableId: 'second-section',
    );

    expect(
      () => parseAgentContextManifest(
        jsonEncode({
          'version': 1,
          'sections': [_entry(filePath: chunk.filePath)],
        }),
        {
          chunk.filePath: [chunk, secondChunk],
        },
      ),
      throwsFormatException,
    );
  });

  test('rejects unknown provenance values', () {
    final entry = _entry(filePath: chunk.filePath, startLine: 1)
      ..['provenance'] = 'unknown';

    expect(
      () => parseAgentContextManifest(
        jsonEncode({
          'version': 1,
          'sections': [entry],
        }),
        {
          chunk.filePath: [chunk],
        },
      ),
      throwsFormatException,
    );
  });

  test('loads a newly added manifest from its real PR patch', () async {
    final manifest = jsonEncode({
      'version': 1,
      'sections': [_entry(filePath: chunk.filePath, startLine: 1)],
    });
    final manifestLines = const LineSplitter().convert(manifest);
    final patch = [
      '@@ -0,0 +1,${manifestLines.length} @@',
      ...manifestLines.map((line) => '+$line'),
    ].join('\n');

    final contexts = await loadAgentContextManifest(
      [ChangedFile(path: agentContextManifestPath, diffText: patch)],
      {
        chunk.filePath: [chunk],
      },
    );

    expect(contexts, contains('greeting-section'));
  });

  test('rejects modified manifests when full content is unavailable', () {
    expect(
      () => materializeAddedFileFromPatch(
        '@@ -1,2 +1,2 @@\n-{"version": 0}\n+{"version": 1}',
      ),
      throwsFormatException,
    );
  });
}

Map<String, dynamic> _entry({required String filePath, int? startLine}) => {
  'filePath': filePath,
  'startLine': ?startLine,
  'agentName': 'Codex',
  'modelName': 'GPT-5',
  'capturedAtLabel': 'Just now',
  'promptVersion': 2,
  'prompt': 'Add a useful greeting and verify the public API.',
  'reasoningSummary': 'Kept the function small and compatible.',
  'outcomeSummary': 'Added a greeting with a focused public surface.',
  'confidenceLabel': 'High',
  'provenance': 'mixed',
  'activities': [
    {
      'kind': 'tool',
      'title': 'Inspected the package',
      'detail': 'Read the library and existing tests.',
      'timeLabel': '10:42:18',
      'command': 'rg "greet" app/lib app/test',
    },
  ],
  'evidence': [
    {
      'label': 'Public API',
      'detail': 'The function is exposed from the library directory.',
      'filePath': filePath,
      'locationLabel': 'lines 1-5',
    },
  ],
};
