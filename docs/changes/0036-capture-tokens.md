# 0036 — Personal capture tokens, replacing the service-role key

## What changed

Two new Edge Functions and a new table (`capture_tokens`) that let a real, individual SapphireAI user authenticate a captured-context write without holding the Supabase **service-role key** — a master credential that bypasses row-level security entirely, which is what the AI-context capture CLI (`capture/`) has required directly since it was built.

- **`create-capture-token`**: a signed-in user calls this to generate a personal token (like a GitHub personal access token) — shown once, only its SHA-256 hash ever stored.
- **`capture-context`**: takes that raw token plus the same section data `capture/lib/supabase_writer.dart` already writes directly, resolves which real user the token belongs to, and performs the writes itself, using its own internal service-role key that never leaves the function.

This is the backend half of a larger, explicitly-scoped project: eventually, a real VS Code extension a user installs will watch their local Claude Code session files and upload using this same personal-token pipeline, instead of anyone needing to run a CLI with a master key by hand. The extension itself is a separate, much larger piece of work, not built this session — see "What's not done" below.

## Why

The existing capture CLI works, but only for one person: whoever holds the service-role key. That key bypasses every row-level security policy in the database — handing it to other users so they could capture their own sessions would mean handing out a master key to the whole project, not a scoped credential. This was already flagged as an open gap in `BACKEND.md`'s "Not done yet" section before this session. The user asked directly to build toward "an extension that listens to the whole conversation" so other users could eventually capture their own; this is the first, backend piece of that — proving the per-user auth model works before building anything that depends on it.

## Design

Two real questions got resolved in conversation before writing any code:

1. **What captures the conversation** — a real VS Code/JetBrains extension, not a simpler always-running background watcher process. VS Code chosen to start (larger install base, a much simpler extension API than JetBrains' Kotlin/IntelliJ Platform SDK).
2. **How a capture proves it's really that user** — a personal token generated from the user's own profile, not a full GitHub-OAuth device-code flow run from inside an extension/CLI context. Much simpler to build, and the token's only job is proving "this is a real SapphireAI user," not scoping *which* `ai_contexts` rows it can touch — that table is already shared/writable by any signed-in user (see `0003_ai_contexts.sql`'s own reasoning: agent context describes the PR itself, not one reviewer's private opinion).

Given that, `capture_tokens`' RLS is narrower than `ai_contexts`': a token is private to the user who created it (`auth.uid() = user_id`), unlike agent context which any signed-in user can read/write.

`capture-context` is deployed with Supabase's platform "Verify JWT" check turned **off** — a capture token isn't a Supabase-issued JWT, so leaving that check on would reject every real request before the function's own code (which does the real check) ever ran. This is the first function in the project with that setting flipped; every other function relies on the platform check plus, for security-sensitive ones, an additional `/auth/v1/user` call for a real GitHub identity. `capture-context` still authenticates, just entirely in its own code rather than partly via the platform.

## What was tested

Every step verified directly against the deployed functions and real data, not assumed:

- `create-capture-token` correctly rejects a request carrying only the publishable key (no real user behind it) — 401.
- `capture-context` correctly rejects a bogus/unknown token — 401.
- `capture-context` correctly accepts a real token (manually inserted into `capture_tokens` via the service-role key, standing in for one `create-capture-token` would actually issue, since testing the full sign-in flow needs a browser this session doesn't have) and writes a real section to PR #50 (`akhilsrivatsa/Sapphire-AI#50`).
- `deno fmt` / `deno lint` / `deno check`: clean on `capture-context/index.ts`, `create-capture-token/index.ts`, `_shared/capture_auth.ts`.

**A real mistake, caught and fixed during testing**: the manual write-path test used PR #50's real `reminder.dart` file, and `capture-context` replaces existing rows for the same `(pull_request_id, file_path, start_line)` — so the test write briefly overwrote real, previously-captured context for that file with the test payload. Caught immediately, fixed by re-running the capture CLI for PR #50 afterward to restore the correct data. Worth remembering for real use later: any capture write for a file that's already been captured *replaces* what was there, by design (same semantics `supabase_writer.dart` already has) — not something to reach for casually against real data without meaning to.

## Same-day follow-ups (both closed the gaps flagged above)

- **`capture/` (the CLI) now supports a personal token.** `CAPTURE_TOKEN` in the environment (checked before `SUPABASE_SERVICE_ROLE_KEY`) sends captured sections to `capture-context` instead of writing directly with the service-role key. Also fixed the README, which never documented the Supabase write path at all before this.
- **A real profile-page UI** (`app/lib/capture_tokens.dart`, wired into `app/lib/profile_page.dart`): generate a token (shown once), see existing tokens with created/last-used/revoked status, revoke one. Built specifically to remove the browser-console workaround this doc originally described as the only way to call `create-capture-token` — asked for directly after that workaround turned out to be more manual than wanted.

## What's not done / known gaps

- **The actual VS Code extension doesn't exist.** This session only built the backend and the pieces that call it directly (CLI, profile page). The extension itself — watching local session files, diffing against a base branch, deciding which PR to attach captured context to, packaging/distribution — is a separate, much larger project, explicitly scoped as the next piece but not started.
- ~~No real end-to-end test of the full new path~~ **Done 2026-09-06**: a real token generated from the real profile-page button, used by the real VS Code extension (not the CLI) against real PR #50, landed correctly in `ai_contexts` — verified directly against Supabase afterward. See `docs/changes/0037-vscode-capture-extension.md`.
