# sapphireai-capture (VS Code extension)

Captures AI coding-session context (prompts, reasoning, edits) for SapphireAI's review page, from inside VS Code instead of a manually-run CLI command. This is a thin VS Code wrapper around the same logic `capture/` (the standalone Dart CLI) already implements — `src/sessionTranscript.ts` and `src/manifestBuilder.ts` are deliberate, faithful ports of `capture/lib/session_transcript.dart` and `capture/lib/manifest_builder.dart`, kept in sync on purpose rather than reinvented, so both clients agree on exactly what counts as a real prompt, how provenance is decided, etc.

**Deliberately on-demand only.** Nothing runs in the background and nothing is watched continuously. Capturing a session is one explicit command, same as running the CLI by hand — this extension does not silently listen to or upload anything without being asked.

## Setup

1. **Get a personal capture token.** Sign into SapphireAI, go to your profile page, click "Generate a new token" under "AI Context Capture." Copy it — it's shown exactly once.
2. **Set it in this extension**: run the command `SapphireAI: Set Capture Token` (Cmd/Ctrl+Shift+P), paste the token. It's stored in VS Code's built-in secret storage (`context.secrets`), not a plain settings file.
3. **Capture a session**: after working on a real PR with Claude Code, run `SapphireAI: Capture This Session`. It will:
   - Find the most recently modified Claude Code session transcript for the current workspace (`~/.claude/projects/<sanitized path>/*.jsonl`).
   - Work out the real base commit to diff against (`git merge-base HEAD origin/main` or `origin/master` — override with the `sapphireai.baseRef` setting if neither applies to your workflow).
   - Work out the GitHub owner/repo from the `origin` git remote, and the PR number via `gh pr view` (if the GitHub CLI is installed and this branch has an open PR) — otherwise it asks.
   - Upload the result via your personal token.

## Developing this extension

```sh
npm install
npm run compile   # or npm run watch
npm test          # compiles, then runs the TypeScript-port unit tests
```

To try it in a real VS Code window: open this folder in VS Code and press F5 (or Run → Start Debugging) to launch an Extension Development Host with it loaded. **This has not been packaged or published to the Marketplace** — there's no `.vsix` to install yet, and no publisher account set up. Trying it means running it from source via F5, not installing it like a normal extension.

## What's the same as the CLI, and what's different

- **Same**: transcript parsing rules, provenance/disagreement logic, the exact section shape sent to `capture-context`.
- **Different**: no `.diffstate/agent-context.json` sidecar fallback (the CLI's local-testing-only path) — this extension only ever uses a personal token; and no `SUPABASE_SERVICE_ROLE_KEY` path at all, on purpose, since an installed extension is exactly the case that credential should never be handed out for.

## Known gaps

- **Not packaged/published.** Real distribution (an actual Marketplace listing, or at least a built `.vsix` someone can install) is a separate next step.
- **No automatic/background capture.** Every capture is a manually-invoked command. A file-watcher that captures automatically on some trigger (e.g. on save, on PR open) is a deliberate non-goal for this version, not an oversight — see the project's "nothing unsolicited" rule.
- **JetBrains is not supported.** VS Code was chosen first (larger install base, simpler extension API); a JetBrains plugin would need a separate implementation (Kotlin/IntelliJ Platform SDK), not a port of this one.
- **PR-number detection depends on the GitHub CLI (`gh`)** being installed and authenticated. Without it, capturing always requires typing the PR number manually.
