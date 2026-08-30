import 'dart:io';

import 'package:diffstate_capture/manifest_builder.dart';
import 'package:diffstate_capture/session_transcript.dart';
import 'package:path/path.dart' as p;

/// Reads a Claude Code session transcript and writes
/// `.diffstate/agent-context.json` for whatever files changed against a
/// base branch -- see this package's README for the full explanation.
///
/// Usage:
///   dart run bin/diffstate_capture.dart [options]
///
/// Options:
///   --repo <path>     Repo root to capture for (default: current directory)
///   --base <ref>      Base branch/ref to diff against (default: master)
///   --session <path>  Session transcript to read (default: the most
///                      recently modified one for this repo's Claude Code
///                      project directory)
///   --out <path>      Where to write the manifest (default:
///                      <repo>/.diffstate/agent-context.json)
void main(List<String> arguments) {
  final options = _parseArgs(arguments);
  final repoRoot = p.normalize(p.absolute(options['repo'] ?? Directory.current.path));
  final base = options['base'] ?? 'master';

  final sessionPath = options['session'] ?? _findMostRecentSession(repoRoot);
  if (sessionPath == null) {
    stderr.writeln('No Claude Code session transcript found for $repoRoot. Pass --session <path> explicitly.');
    exit(1);
  }

  final changedFiles = _changedFiles(repoRoot, base);
  if (changedFiles.isEmpty) {
    stdout.writeln('No files changed against $base in $repoRoot -- nothing to capture.');
    return;
  }

  final session = parseSessionTranscript(File(sessionPath).readAsStringSync());
  stdout.writeln(
    'Read ${session.prompts.length} prompts and ${session.edits.length} edits from '
    '${p.basename(sessionPath)}.',
  );

  final result = buildManifest(session: session, repoRoot: repoRoot, changedFilePaths: changedFiles);
  final sectionCount = (result.manifestJson['sections'] as List).length;

  if (sectionCount == 0) {
    stdout.writeln('None of the changed files in this diff were touched by this session -- nothing to write.');
    return;
  }

  final outPath = options['out'] ?? p.join(repoRoot, '.diffstate', 'agent-context.json');
  File(outPath)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync('${encodeManifest(result.manifestJson)}\n');

  stdout.writeln('Wrote $sectionCount section(s) to $outPath');
  for (final skipped in result.skippedFiles) {
    stdout.writeln('  skipped: $skipped');
  }
}

Map<String, String> _parseArgs(List<String> arguments) {
  final options = <String, String>{};
  for (var i = 0; i < arguments.length - 1; i++) {
    if (arguments[i].startsWith('--')) {
      options[arguments[i].substring(2)] = arguments[i + 1];
    }
  }
  return options;
}

/// Every file path (relative to [repoRoot]) that differs between [base]
/// and the current working tree -- covers both committed and
/// not-yet-committed changes, since a session's edits are often still
/// uncommitted when this runs.
Set<String> _changedFiles(String repoRoot, String base) {
  final result = Process.runSync('git', ['diff', '--name-only', base], workingDirectory: repoRoot);
  if (result.exitCode != 0) {
    stderr.writeln('git diff against $base failed: ${result.stderr}');
    exit(1);
  }
  return (result.stdout as String).split('\n').map((line) => line.trim()).where((line) => line.isNotEmpty).toSet();
}

/// Finds the most recently modified `.jsonl` session transcript for this
/// repo's Claude Code project directory (`~/.claude/projects/<sanitized
/// path>/`), matching how Claude Code names that directory.
String? _findMostRecentSession(String repoRoot) {
  final home = Platform.environment['HOME'];
  if (home == null) return null;

  final sanitized = repoRoot.replaceAll('/', '-');
  final projectDir = Directory(p.join(home, '.claude', 'projects', sanitized));
  if (!projectDir.existsSync()) return null;

  final transcripts = projectDir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.jsonl'))
      .toList()
    ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));

  return transcripts.isEmpty ? null : transcripts.first.path;
}
