# sapphireai-capture (VS Code extension)

Captures AI coding-session context (prompts, reasoning, edits) for SapphireAI's review page, from inside VS Code instead of a manually-run CLI command. This is a thin VS Code wrapper around the same logic `capture/` (the standalone Dart CLI) already implements — `src/sessionTranscript.ts` and `src/manifestBuilder.ts` are deliberate, faithful ports of `capture/lib/session_transcript.dart` and `capture/lib/manifest_builder.dart`, kept in sync on purpose rather than reinvented, so both clients agree on exactly what counts as a real prompt, how provenance is decided, etc.

**Manual by default, opt into automatic.** Nothing is captured or uploaded until you explicitly do one of two things: run "Capture This Session" yourself, or turn on auto-capture once (`sapphireai.autoCaptureOnPush`) — after which every fully-pushed commit on a branch with an open PR is captured automatically, no further action needed. There is no third option where this extension captures or uploads anything before one of those two explicit actions.

## Setup

1. **Get a personal capture token.** Sign into SapphireAI, go to your profile page, click "Generate a new token" under "AI Context Capture." Copy it — it's shown exactly once.
2. **Set it in this extension**: run the command `SapphireAI: Set Capture Token` (Cmd/Ctrl+Shift+P), paste the token. It's stored in VS Code's built-in secret storage (`context.secrets`), not a plain settings file.
3. **Capture a session**, either way:
   - **Manually**: after working on a real PR with Claude Code, run `SapphireAI: Capture This Session`.
   - **Automatically**: run `SapphireAI: Toggle Auto-Capture on Push` once (or set `sapphireai.autoCaptureOnPush` to `true` directly). From then on, every commit you push to a branch with an open PR is captured with no further action — checked every few minutes in the background, only ever acting on a commit that's fully pushed (not ahead/behind its remote) and not already captured. Needs the GitHub CLI (`gh`) installed and authenticated, since there's no one to ask for the PR number in the background.

Either path:
   - Finds the most recently modified Claude Code session transcript for the current workspace (`~/.claude/projects/<sanitized path>/*.jsonl`).
   - Works out the real base commit to diff against (`git merge-base HEAD origin/main` or `origin/master` — override with the `sapphireai.baseRef` setting if neither applies to your workflow).
   - Works out the GitHub owner/repo from the `origin` git remote, and the PR number via `gh pr view` (the manual command asks directly if `gh` can't resolve one; the automatic path just waits for the next push once a PR exists).
   - Uploads the result via your personal token.

## Developing this extension

```sh
npm install
npm run compile   # or npm run watch
npm test          # compiles, then runs the TypeScript-port unit tests
```

To try it from source: open this folder in VS Code and press F5 (or Run → Start Debugging) to launch an Extension Development Host with it loaded.

To install it for real, without any of that: grab the `.vsix` from the [latest release](https://github.com/akhilsrivatsa/Sapphire-AI/releases) and either use the Extensions view's "Install from VSIX..." command, or `code --install-extension sapphireai-capture-<version>.vsix`. **Not on the VS Code Marketplace** — that needs a Microsoft/Azure DevOps publisher account, a separate step from packaging.

To build a fresh `.vsix` yourself: `npm run compile && npx @vscode/vsce package` (needs Node ≥ 20 for `vsce` itself, even though the extension's own runtime target is lower).

## What's the same as the CLI, and what's different

- **Same**: transcript parsing rules, provenance/disagreement logic, the exact section shape sent to `capture-context`.
- **Different**: no `.diffstate/agent-context.json` sidecar fallback (the CLI's local-testing-only path) — this extension only ever uses a personal token; and no `SUPABASE_SERVICE_ROLE_KEY` path at all, on purpose, since an installed extension is exactly the case that credential should never be handed out for.

## Known gaps

- **Not on the Marketplace.** Installable today via the `.vsix` on [GitHub Releases](https://github.com/akhilsrivatsa/Sapphire-AI/releases), not a Marketplace search. A real listing needs a publisher account, a separate step.
- **Auto-capture polls, it doesn't hook a real git push event.** VS Code's Git extension API has no reliable "a push just happened" signal, so it checks every few minutes whether HEAD is fully pushed and different from the last commit it captured. Not instant, but never redundant either.
- **Auto-capture needs `gh`.** Without the GitHub CLI installed and authenticated, it can detect a fully-pushed commit but not which PR to attach it to, so it just waits rather than asking (there's no one to ask in the background).
- **JetBrains is not supported.** VS Code was chosen first (larger install base, simpler extension API); a JetBrains plugin would need a separate implementation (Kotlin/IntelliJ Platform SDK), not a port of this one.
- **PR-number detection depends on the GitHub CLI (`gh`)** being installed and authenticated. Without it, capturing always requires typing the PR number manually.
