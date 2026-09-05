# diffstate_capture

Reads a Claude Code session transcript and captures agent context for a real pull request — writing straight to Supabase (`ai_contexts` and its child tables), the same data `app/lib/agent_context_supabase.dart` reads for the review page's provenance badges and "Agent context" drawer.

This is a standalone Dart package, separate from `app/` (which is web-only) — this tool needs `dart:io` to read local session files and run `git`, neither of which a browser can do.

## Usage

From this directory:

```sh
dart pub get
dart run bin/diffstate_capture.dart \
  --repo /path/to/your/repo \
  --base master \
  --github-owner your-org \
  --github-repo your-repo \
  --pr 123
```

By default it looks for the most recently modified Claude Code session transcript for that repo (`~/.claude/projects/<sanitized path>/*.jsonl`) and diffs the working tree against `--base`. **`--base` must be the actual commit/branch this PR forked from at the time it forked** — not just "master" if master has since moved on, or the capture will pick up unrelated files that happen to differ from master's *current* tip. Both `--session` and `--base` are overridable, same as `--repo`.

Real access control needs one of these two environment variables set (tried in this order):

1. **`CAPTURE_TOKEN`** — a personal token from the `create-capture-token` Edge Function, sent to `capture-context`. The real, per-user path: proves this capture is from one specific signed-in SapphireAI user. Generate one by calling `create-capture-token` while signed in (there's no profile-page UI for this yet).
2. **`SUPABASE_SERVICE_ROLE_KEY`** — writes directly, bypassing row-level security entirely. A master credential — never share it or commit it anywhere. Kept only until every caller has switched to a personal token.

Without either (or without all three of `--github-owner`/`--github-repo`/`--pr`), it falls back to writing `.diffstate/agent-context.json`, which has **no access control at all** — only for quick local testing, never commit real captured content this way.

## What it actually captures, and how

- **Prompts** — every real user message in the session, verbatim, in order. Not summarized.
- **Provenance** (`agent` / `mixed`) — a real text comparison, not a guess: does the AI's last edit for a file still appear verbatim in the file's current content? If yes, `agent`. If the file changed since, `mixed`. A file the AI never touched gets no entry at all — this tool only reports on what it has real data about.
- **Disagreement** — flagged when a file was touched across more than one distinct prompt (the person came back and asked for something different). The summary just states how many prompts touched it; it doesn't try to characterize *what* changed.
- **Activities** — the real sequence of prompt → edit events for that file, with real timestamps and real (truncated) content, not invented.
- **Reasoning / outcome summaries** — the assistant's own explanation text from immediately before/after the edit, trimmed to a length limit. Not re-summarized by a second model call.

## What it deliberately does not do (yet)

- **No `confidenceLabel` signal** — always reports "Not independently verified". Building a real one (e.g. "tests passed after this edit") would mean parsing tool-call results for check commands, which this v1 doesn't do.
- **No `evidence` extraction** — always empty. The schema supports citing specific supporting files/locations; this version doesn't try to infer that from `Read`/`Grep` tool calls yet.
- **One manifest entry per file, not per section** — if a PR's diff for one file has more than one separate hunk, this tool can't currently target a specific one (the underlying frontend parser requires an explicit `startLine` in that case, and this tool doesn't yet compute which diff hunk a given edit actually falls in).
- **No "code the human never actually looked at" flag** — not in the current manifest schema at all (see the conversation that scoped this; it needs a schema addition on the frontend side first).
- **Claude Code only.** The parser (`lib/session_transcript.dart`) is intentionally separated from the manifest builder specifically so a second agent's transcript format could plug in later without touching `manifest_builder.dart` — but only one parser exists today.

## Testing

```sh
dart test
```

Unit tests use small synthetic transcripts (`test/session_transcript_test.dart`, `test/manifest_builder_test.dart`), not a real session — real-session testing is documented separately in this feature's `docs/changes/` entry, since a real transcript is too large and non-deterministic to check in as a fixture.
