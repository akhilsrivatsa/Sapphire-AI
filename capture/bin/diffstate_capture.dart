import 'dart:io';

import 'package:diffstate_capture/capture_context_client.dart';
import 'package:diffstate_capture/manifest_builder.dart';
import 'package:diffstate_capture/session_transcript.dart';
import 'package:diffstate_capture/supabase_writer.dart';
import 'package:path/path.dart' as p;

const _supabaseUrl = 'https://vtndflbwyjhpxdmuxzlb.supabase.co';

/// Reads a Claude Code session transcript and captures agent context for
/// whatever files changed against a base branch -- see this package's
/// README for the full explanation.
///
/// Usage:
///   dart run bin/diffstate_capture.dart [options]
///
/// Options:
///   --repo <path>          Repo root to capture for (default: current directory)
///   --base <ref>           Base branch/ref to diff against (default: master)
///   --session <path>       Session transcript to read (default: the most
///                          recently modified one for this repo's Claude
///                          Code project directory)
///   --github-owner <name>  Repo owner on GitHub, needed to write to Supabase
///   --github-repo <name>   Repo name on GitHub, needed to write to Supabase
///   --pr <number>          PR number, needed to write to Supabase
///
/// Writes to Supabase (`ai_contexts` and its child tables) via one of
/// two paths, tried in this order, when --github-owner/--github-repo/
/// --pr are all given:
///
///   1. CAPTURE_TOKEN in the environment -- a personal token from
///      `create-capture-token`, sent to the `capture-context` Edge
///      Function. The real, per-user path: proves this capture is from
///      one specific signed-in SapphireAI user, without ever touching a
///      master credential.
///   2. SUPABASE_SERVICE_ROLE_KEY in the environment -- writes directly
///      with the service-role key, bypassing row-level security
///      entirely. Kept only until every caller has switched to a
///      personal token; do not hand this key to anyone else.
///
/// Otherwise falls back to writing `.diffstate/agent-context.json` (or
/// wherever --out points), which has no access control at all: only
/// useful for quick local testing.
void main(List<String> arguments) async {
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
  final sections = result.manifestJson['sections'] as List;

  if (sections.isEmpty) {
    stdout.writeln('None of the changed files in this diff were touched by this session -- nothing to write.');
    return;
  }

  final captureToken = Platform.environment['CAPTURE_TOKEN'];
  final serviceRoleKey = Platform.environment['SUPABASE_SERVICE_ROLE_KEY'];
  final githubOwner = options['github-owner'];
  final githubRepo = options['github-repo'];
  final prNumber = int.tryParse(options['pr'] ?? '');
  final hasPrTarget = githubOwner != null && githubRepo != null && prNumber != null;

  if (captureToken != null && hasPrTarget) {
    final client = CaptureContextClient(supabaseUrl: _supabaseUrl, captureToken: captureToken);
    final written = await client.capture(
      owner: githubOwner,
      repo: githubRepo,
      number: prNumber,
      sections: sections.cast<Map<String, dynamic>>(),
    );
    stdout.writeln(
      'Wrote $written section(s) to Supabase for $githubOwner/$githubRepo#$prNumber '
      '(via personal capture token).',
    );
  } else if (serviceRoleKey != null && hasPrTarget) {
    final writer = SupabaseWriter(supabaseUrl: _supabaseUrl, serviceRoleKey: serviceRoleKey);
    final pullRequestId = await writer.upsertPullRequest(owner: githubOwner, repo: githubRepo, number: prNumber);
    for (final section in sections.cast<Map<String, dynamic>>()) {
      await writer.writeSection(pullRequestId: pullRequestId, section: section);
    }
    stdout.writeln(
      'Wrote ${sections.length} section(s) to Supabase for $githubOwner/$githubRepo#$prNumber '
      '(via service-role key -- consider switching to CAPTURE_TOKEN instead).',
    );
  } else {
    stdout.writeln(
      'Neither CAPTURE_TOKEN nor SUPABASE_SERVICE_ROLE_KEY is set, and/or --github-owner/--github-repo/--pr '
      'not given -- falling back to the git sidecar file. This has no access control: only use it for local '
      'testing, never commit real captured content this way.',
    );
    final outPath = options['out'] ?? p.join(repoRoot, '.diffstate', 'agent-context.json');
    File(outPath)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('${encodeManifest(result.manifestJson)}\n');
    stdout.writeln('Wrote ${sections.length} section(s) to $outPath');
  }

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
