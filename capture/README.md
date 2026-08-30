# diffstate_capture

Reads a Claude Code session transcript and writes `.diffstate/agent-context.json` — the manifest format SapphireAI's review page already knows how to display (see `app/lib/agent_context_manifest.dart` in the main app, and `frontend.md`'s "Agent context contract").

This is a standalone Dart package, separate from `app/` (which is web-only) — this tool needs `dart:io` to read local session files and run `git`, neither of which a browser can do.

## Usage

From this directory:

```sh
dart pub get
dart run bin/diffstate_capture.dart --repo /path/to/your/repo --base master
```

By default it looks for the most recently modified Claude Code session transcript for that repo (`~/.claude/projects/<sanitized path>/*.jsonl`) and diffs the working tree against `master`. Both are overridable:

```sh
dart run bin/diffstate_capture.dart \
  --repo /path/to/repo \
  --base origin/main \
  --session ~/.claude/projects/-path-to-repo/some-session.jsonl \
  --out /path/to/repo/.diffstate/agent-context.json
```

Run it, then commit the resulting `.diffstate/agent-context.json` alongside your code changes — that's the whole integration. The SapphireAI review page picks it up automatically once it's part of a PR.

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
