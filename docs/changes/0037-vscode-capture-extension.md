# 0037 — VS Code extension for AI-context capture

## What changed

A new standalone project, `vscode-extension/`: a VS Code extension (`sapphireai-capture`) that captures AI coding-session context from inside the editor, instead of a manually-run CLI command in a terminal. Two commands:

- **`SapphireAI: Set Capture Token`** — paste a personal capture token (from the profile page, `docs/changes/0036-capture-tokens.md`), stored in VS Code's built-in secret storage.
- **`SapphireAI: Capture This Session`** — finds the current workspace's most recent Claude Code session transcript, works out which of its edits belong to the current PR, and uploads via the personal token.

**Deliberately on-demand only, same as everything else this project has built.** Nothing runs automatically or in the background — capturing is one explicit command, not a silent watcher. This was a conscious choice, not an oversight: it matches the "nothing unsolicited" rule that shaped every other feature this session (Explain/Show usage/Dry run/Split all wait to be asked; the Split tab itself was fixed earlier this session specifically because it *wasn't* waiting to be asked).

## Why a port, not a wrapper around the existing CLI

The extension needs to work inside *any* developer's own project — not just this repo — so it can't shell out to the Dart CLI living in this repo's `capture/` folder; it has to carry its own capture logic. Two ways to do that were considered:

1. Bundle `capture/`'s Dart code as a compiled native executable (`dart compile exe`) inside the extension, invoked as a subprocess.
2. Port the parsing/building logic directly to TypeScript, running natively in the VS Code extension host's Node.js runtime.

Went with (2): no per-platform binary to build and bundle (macOS/Windows/Linux would each need their own `dart compile exe` output), no Dart runtime dependency for the end user at all — just Node, which every VS Code install already has. The cost is a second implementation of the same logic to keep in sync; `src/sessionTranscript.ts` and `src/manifestBuilder.ts` are written as deliberate, faithful ports of `capture/lib/session_transcript.dart` and `capture/lib/manifest_builder.dart` specifically to keep that cost visible and minimal, not as an excuse to diverge.

## How it fits together

- `src/sessionTranscript.ts` — parses a Claude Code `.jsonl` transcript into prompts and file edits. Same rules as the Dart original: a `type: "user"` message with only `tool_result` blocks isn't a real prompt; an edit is tagged with whatever prompt/reasoning was most recently active, not a reconstructed "turn."
- `src/manifestBuilder.ts` — turns a parsed session + a PR's changed-file set into the same section shape `capture-context` expects. Same provenance rule (does the AI's last edit for a file still appear verbatim in the file's current content?) and disagreement rule (touched across more than one distinct prompt) as the Dart original.
- `src/git.ts` — shells out to `git`/`gh` (no library) for changed files, the real merge-base (not just "master" — see the real mistake this exact category of bug caused earlier, `docs/changes/0036-capture-tokens.md`), owner/repo from the `origin` remote, and PR number via `gh pr view`.
- `src/captureClient.ts` — posts to `capture-context`, same contract the CLI's `CaptureContextClient` uses.
- `src/extension.ts` — VS Code activation, the two commands, and the orchestration between the pieces above.

## What was tested

- `npm run compile`: clean, no TypeScript errors.
- `npm test`: 10 tests, all passing — `sessionTranscript.test.ts` and `manifestBuilder.test.ts` cover the same scenarios `capture/test/session_transcript_test.dart` and `capture/test/manifest_builder_test.dart` already do (plain-text prompt extraction, tool-result messages correctly ignored, an `Edit` tool call captured with its active prompt/reasoning, a malformed JSONL line skipped rather than throwing, an edit with no active prompt ignored, agent-vs-mixed provenance, disagreement across prompts, a file outside the diff skipped, a file no longer on disk skipped and reported).

## What's not done / known gaps

- ~~Not packaged or published~~ **Packaged 2026-09-06** as a real, installable `.vsix`, published as a GitHub Release asset (`vscode-extension-v0.2.0`) — verified by actually running `code --install-extension` against it, no source or Extension Development Host needed. **Not on the VS Code Marketplace** — that needs a Microsoft/Azure DevOps publisher account tied to a real person, a separate step not done. No LICENSE file either — the project has no declared license yet at all, a real decision outside the scope of packaging itself.
- ~~Not driven inside a real VS Code window this session~~ **Done 2026-09-06**: the user ran it for real — F5, a real token from the profile page, "Capture This Session" against real PR #50 — and it correctly captured all 7 changed files, verified directly against Supabase afterward. Real friction points found and fixed along the way, none in the extension's own logic:
  - VS Code's F5 needs `.vscode/launch.json`/`tasks.json` to exist at all (added in a follow-up commit).
  - The target project to capture *from* can't share a working tree with the extension's own source — checking out an older branch in the same directory as `vscode-extension/` deletes the extension's files if that branch predates it. Fixed by merging `master` forward into the test branch rather than using a bare checkout or a separate worktree (a separate worktree path doesn't work either — Claude Code's session-transcript directory is keyed to the exact folder path a session ran in, so the target folder must be the same path the real session used).
  - VS Code's "reuse an already-open window for the same folder" behavior got in the way of opening the target folder specifically inside the Extension Development Host; resolved by launching a new dev-host window directly from the terminal (`code --new-window --extensionDevelopmentPath=... <target>`) instead of File → Open Folder.
- **No automatic/background capture**, by design (see above) — not a gap so much as a boundary worth stating plainly, since it's the opposite of what "an extension that listens to the whole conversation" might suggest at first.
- **JetBrains isn't supported.** VS Code only, per the earlier decision to start with one platform rather than both.
- **PR-number detection needs the GitHub CLI.** Without `gh` installed and authenticated, every capture requires typing the PR number by hand.
