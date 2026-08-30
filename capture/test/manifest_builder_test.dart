import 'dart:io';

import 'package:diffstate_capture/manifest_builder.dart';
import 'package:diffstate_capture/session_transcript.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

TranscriptPrompt _prompt(int index, String text) =>
    TranscriptPrompt(index: index, timestamp: DateTime(2026, 1, 1), text: text);

void main() {
  late Directory repoRoot;

  setUp(() {
    repoRoot = Directory.systemTemp.createTempSync('diffstate_capture_test_');
  });

  tearDown(() {
    repoRoot.deleteSync(recursive: true);
  });

  group('buildManifest', () {
    test('marks a file as agent-generated when the current content still matches the last edit', () {
      final filePath = p.join(repoRoot.path, 'lib/foo.dart');
      File(filePath).createSync(recursive: true);
      File(filePath).writeAsStringSync('final agent output');

      final prompt = _prompt(0, 'Write foo');
      final session = ParsedSession(
        prompts: [prompt],
        edits: [
          TranscriptEdit(
            filePath: filePath,
            timestamp: DateTime(2026, 1, 1),
            resultingText: 'final agent output',
            prompt: prompt,
            reasoning: 'Wrote a straightforward implementation.',
          ),
        ],
      );

      final result = buildManifest(session: session, repoRoot: repoRoot.path, changedFilePaths: {'lib/foo.dart'});

      final sections = result.manifestJson['sections'] as List;
      expect(sections, hasLength(1));
      expect(sections.single['provenance'], 'agent');
      expect(sections.single['filePath'], 'lib/foo.dart');
    });

    test('marks a file as mixed when the current content no longer matches the last edit', () {
      final filePath = p.join(repoRoot.path, 'lib/foo.dart');
      File(filePath).createSync(recursive: true);
      File(filePath).writeAsStringSync('a human rewrote this entirely');

      final prompt = _prompt(0, 'Write foo');
      final session = ParsedSession(
        prompts: [prompt],
        edits: [
          TranscriptEdit(
            filePath: filePath,
            timestamp: DateTime(2026, 1, 1),
            resultingText: 'the agent original version',
            prompt: prompt,
            reasoning: null,
          ),
        ],
      );

      final result = buildManifest(session: session, repoRoot: repoRoot.path, changedFilePaths: {'lib/foo.dart'});

      expect((result.manifestJson['sections'] as List).single['provenance'], 'mixed');
    });

    test('flags disagreement when a file was touched across more than one prompt', () {
      final filePath = p.join(repoRoot.path, 'lib/foo.dart');
      File(filePath).createSync(recursive: true);
      File(filePath).writeAsStringSync('second version');

      final firstPrompt = _prompt(0, 'Write foo');
      final secondPrompt = _prompt(1, 'Actually, do it differently');
      final session = ParsedSession(
        prompts: [firstPrompt, secondPrompt],
        edits: [
          TranscriptEdit(
            filePath: filePath,
            timestamp: DateTime(2026, 1, 1),
            resultingText: 'first version',
            prompt: firstPrompt,
            reasoning: null,
          ),
          TranscriptEdit(
            filePath: filePath,
            timestamp: DateTime(2026, 1, 2),
            resultingText: 'second version',
            prompt: secondPrompt,
            reasoning: null,
          ),
        ],
      );

      final result = buildManifest(session: session, repoRoot: repoRoot.path, changedFilePaths: {'lib/foo.dart'});

      final section = (result.manifestJson['sections'] as List).single as Map;
      expect(section['disagreementDetected'], isTrue);
      expect(section['promptVersion'], 2);
    });

    test('skips a file the session touched but that is not part of this diff', () {
      final filePath = p.join(repoRoot.path, 'lib/untouched_by_pr.dart');
      File(filePath).createSync(recursive: true);
      File(filePath).writeAsStringSync('content');

      final prompt = _prompt(0, 'Edit something else entirely');
      final session = ParsedSession(
        prompts: [prompt],
        edits: [
          TranscriptEdit(
            filePath: filePath,
            timestamp: DateTime(2026, 1, 1),
            resultingText: 'content',
            prompt: prompt,
            reasoning: null,
          ),
        ],
      );

      final result = buildManifest(
        session: session,
        repoRoot: repoRoot.path,
        changedFilePaths: {'lib/some_other_file.dart'}, // doesn't include untouched_by_pr.dart
      );

      expect(result.manifestJson['sections'], isEmpty);
    });

    test('skips and reports a file that no longer exists on disk', () {
      final missingPath = p.join(repoRoot.path, 'lib/deleted.dart');
      final prompt = _prompt(0, 'Write it');
      final session = ParsedSession(
        prompts: [prompt],
        edits: [
          TranscriptEdit(
            filePath: missingPath,
            timestamp: DateTime(2026, 1, 1),
            resultingText: 'content',
            prompt: prompt,
            reasoning: null,
          ),
        ],
      );

      final result = buildManifest(session: session, repoRoot: repoRoot.path, changedFilePaths: {'lib/deleted.dart'});

      expect(result.manifestJson['sections'], isEmpty);
      expect(result.skippedFiles, hasLength(1));
    });
  });
}
