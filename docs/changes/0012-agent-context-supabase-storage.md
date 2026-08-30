# Agent context moves to Supabase (phase 11C)

## What problem this solves

The git-committed `.diffstate/agent-context.json` sidecar (phase 11A/11B) that proved out the frontend UI and the capture tool has no access control at all — anyone who can read the repo can read every captured prompt and reasoning summary, forever, in git history. This stopped being a theoretical concern the moment a real captured prompt (not a fixture) got pushed to this repo as part of testing the capture CLI, and the person whose conversation it was noticed and asked why.

## What changed

**`supabase/migrations/0003_ai_contexts.sql`** (previous commit on this branch) — three new tables (`ai_contexts`, `ai_context_activities`, `ai_context_evidence`) mirroring the exact shape `app/lib/agent_context.dart` already defines, RLS-scoped the same way `pull_requests`/`sections` already are (any signed-in user can read/write — this describes how a PR was built, a shared fact every reviewer should see the same version of, not a private opinion like `review_states`). Applied to the live project.

**`app/lib/agent_context_manifest.dart`** — extracted `matchDiffChunk()` (file path + optional start line → the right `DiffChunk`) out of the git-manifest parser into its own function, so it can be shared by both sources of agent context instead of existing only inside the JSON-parsing code.

**`app/lib/agent_context_supabase.dart`** (new) — `loadAgentContextFromSupabase(pullRequestId, chunksByFilePath)`, same return shape as the existing `loadAgentContextManifest`. Queries `ai_contexts` for the PR, then its activities and evidence, and matches each row to a diff chunk via the same `matchDiffChunk()` the git-file path uses.

**`app/lib/review_page.dart`** — now calls `loadAgentContextFromSupabase` whenever `pullRequestId` is available (any real PR with persistence on), falling back to the original `loadAgentContextManifest` only for preview mode (`?preview=1`), which skips persistence entirely by design and so has no `pullRequestId` to key a Supabase read off.

**`capture/lib/supabase_writer.dart`** (new) — writes captured sections to Supabase using the **service role key**, not a signed-in user's session (a CLI tool has no browser to run the GitHub OAuth flow through — same reasoning the GitHub App's Edge Functions already use: a trusted secret held server-side, not an impersonated person). Delete-then-insert per `(pull_request_id, file_path, start_line)` rather than upsert, since a `null` `start_line` (the common case — one entry per file) doesn't collide against itself under Postgres's normal unique-constraint rules.

**`capture/bin/diffstate_capture.dart`** — now writes to Supabase when `SUPABASE_SERVICE_ROLE_KEY` is set and `--github-owner`/`--github-repo`/`--pr` are given. Falls back to the git sidecar file otherwise, printed as an explicit warning that path has no access control — kept only for quick local testing, not meant for real use.

**`.diffstate/agent-context.json`** — removed from the working tree. It demonstrated PR #12's own capture before this pivot; that PR's real agent context now lives in Supabase instead, so keeping the file around would have kept the exact privacy problem this change fixes.

## How it fits together

```
capture/ (with SUPABASE_SERVICE_ROLE_KEY + --github-owner/--github-repo/--pr)
  │
  writer.upsertPullRequest() → pull_request_id
  │
  for each captured section:
    writer.writeSection() → delete any existing row for (pull_request_id, file_path, start_line),
                             insert fresh ai_contexts + ai_context_activities + ai_context_evidence
  │
  ▼
Supabase (ai_contexts, RLS: any signed-in user can read/write)
  │
  ▲
  │
review_page.dart, for a real PR with persistence on:
  pullRequestId != null → loadAgentContextFromSupabase(pullRequestId, chunksByFilePath)
                             │
                             matchDiffChunk() → same matching logic the git-file path always used
```

## Worth understanding, not obvious from a skim

- **This was an explicit, direct authorization to change a file the frontend side owns** ("change frontend contract if needed"), not something done unilaterally on a hunch. `agent_context_manifest.dart` and `review_page.dart` are previously frontend-authored files; `frontend.md` is updated in this same change to reflect it, so the change isn't a surprise the next time someone looks.
- **The git-sidecar path isn't deleted, only demoted to a fallback.** Preview mode (`?preview=1`) explicitly has no persistence and so no `pullRequestId` — it still needs *some* source, and the original manifest path is a reasonable one for a mode that was already opting out of real storage.
- **Service role key, not RLS, protects the write path.** The capture tool bypasses row-level security entirely by design (it has no user session to act as) — this is the same trust model as the GitHub App's private key, not a weaker one, but worth being clear-eyed that `SUPABASE_SERVICE_ROLE_KEY` in the wrong hands can read or write anything in the database, not just agent context.
- **Delete-then-insert, not upsert, and not atomic.** Two separate HTTP calls — fine for one person running a CLI tool locally, not safe if two capture runs for the same PR ever happened concurrently. Not a real risk at today's scale, worth knowing if this tool is ever run from CI.

## What was actually tested

- `dart analyze` clean in both `app/` and `capture/`.
- `dart test`: 33/33 in `app/` (confirms extracting `matchDiffChunk()` didn't change behavior for the existing git-manifest tests), 11/11 in `capture/`.
- **Real end-to-end write**: ran the capture tool against this actual PR's real diff and this session's real transcript, with `SUPABASE_SERVICE_ROLE_KEY` and real `--github-owner`/`--github-repo`/`--pr` — wrote 13 sections to the live database. Verified directly via SQL that all 13 rows, correctly joined to the right `pull_requests` row, with correct activity counts, exist.
- **Real end-to-end read, cross-validated independently of the checked-in code path**: since `agent_context_supabase.dart` uses the app's browser-bound Supabase client singleton (can't run on the plain Dart VM the way the git-manifest parser could), wrote a separate throwaway script using its own VM-compatible client (service role key, no browser auth storage) that mirrors the exact same query shape — confirmed all 13 sections and all 115 activity rows read back correctly and matched to the right diff chunk via the real, shared `matchDiffChunk()` function. Script was deleted after use, not committed.
- **Not tested**: rendering this in an actual signed-in browser session against real RLS as an authenticated (not service-role) user — the read-path validation used the service role key to bypass RLS for testing convenience, which proves the query shape is right but not that RLS itself grants the right access to a real signed-in reviewer. Worth a real browser check before trusting this fully.
