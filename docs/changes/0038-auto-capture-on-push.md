# 0038 — Auto-capture on push, opt-in

## What changed

A new setting, `sapphireai.autoCaptureOnPush` (default `false`), and a command to flip it, `SapphireAI: Toggle Auto-Capture on Push`. Once turned on, the VS Code extension checks every few minutes whether the current commit is fully pushed (HEAD matches its upstream) and hasn't already been captured — if a PR exists for that branch, it captures and uploads automatically, with no further action ever needed for that repo again.

Before this, capturing required running `SapphireAI: Capture This Session` by hand every single time. Right after verifying that manual path worked end to end for real (`docs/changes/0037`), the user asked for it to require zero steps per PR going forward.

## Why "opt in once", not fully automatic with no toggle at all

Asked and confirmed directly before writing code. Every other feature in this project is on-demand — nothing runs until a reviewer explicitly asks — specifically because a capture uploads real prompts and reasoning to a database any signed-in teammate can read (`ai_contexts`' RLS is intentionally shared, not private to the author — see `0003_ai_contexts.sql`). Fully automatic with no opt-in at all would remove the last moment someone could notice "I don't want that prompt uploaded" before it becomes visible to others, silently reversing a rule that's held everywhere else in this codebase.

The resolution: automate the *mechanism*, keep exactly one deliberate action — turning the setting on. After that one action, it really is zero steps per PR, which is what was actually being asked for.

## How it works

- **Polling, not a real git hook.** VS Code's built-in Git extension API has no reliable "a push just happened" event, so `runAutoCaptureTick()` runs on a plain `setInterval` (every 3 minutes) instead of trying to hook one.
- **`currentHeadIfFullyPushed()`** (new, `src/git.ts`): compares `git rev-parse HEAD` against `git rev-parse @{u}` — returns the SHA only if they're identical (nothing ahead/behind to push), null otherwise. This is what tells the watcher "there's a genuine pushed commit to consider," not just "something changed locally."
- **Never redundant**: `context.workspaceState` remembers the last SHA captured per `owner/repo`, so a tick that finds the same already-handled commit does nothing. This is recorded regardless of whether that commit actually had anything to capture (e.g. a PR with no session-touched files) — otherwise a quiet PR would get re-checked every three minutes forever instead of only until its next real push.
- **Needs `gh` for the PR number.** The manual command can ask the person directly when `gh pr view` can't resolve one; the automatic path has no one to ask, so it just waits — a tick with no detectable PR does nothing and tries again next time.
- **Shared capture logic.** `runCapture()` is the actual read-transcript/build-manifest/upload work, extracted so both the manual command and the automatic tick call the identical logic rather than maintaining two versions that could drift.
- **Quiet by design when there's nothing to do.** Every one of "not enabled," "no workspace," "nothing pushed," "already captured," "no PR yet" is a silent no-op — the only user-visible messages are a genuine capture succeeding, or (once, not every tick) a warning if auto-capture is on but no token is set yet.

## What was tested

- `npm run compile`: clean.
- `npm test`: the existing 10 tests (session/manifest parsing) still pass unchanged -- this feature's own logic (`runAutoCaptureTick`, the interval, VS Code API calls) is tightly coupled to the `vscode` module and wasn't given dedicated unit tests, consistent with `git.ts`'s existing helpers (which shell out to real `git`/`gh` and also have no dedicated tests) rather than a new gap specific to this change.
- Not run inside a real VS Code window this session — reasoned through and compiled, not watched through an actual push cycle.

## What's not done / known gaps

- **Not driven for real.** Unlike `0037`'s manual path (which the user did drive end to end), this has not been watched through an actual "turn it on, push a commit, wait for the automatic capture" cycle yet.
- **3-minute poll interval is a guess**, not tuned against any real usage data.
- **No per-repository toggle** — the setting is global (`vscode.ConfigurationTarget.Global`), so turning it on applies to every workspace, not just one repo at a time. A workspace-scoped version of the same setting would need a small follow-up if that granularity turns out to matter.
