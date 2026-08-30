# Backend — what exists, and the contract the frontend relies on

Snapshot of the backend side, kept up to date as it changes. Pairs with `frontend.md` (owned by the frontend side — see its "Repository module boundaries" section in `DESIGN.md` for how the two are meant to stay independently deployable). This doc is narrower than `DESIGN.md`/`PROGRESS.md`: what's actually built, and the exact shapes the frontend can depend on.

## Where things live

- **Supabase project**: `vtndflbwyjhpxdmuxzlb` (dashboard: https://supabase.com/dashboard/project/vtndflbwyjhpxdmuxzlb). Postgres + auto-generated REST API + Auth + Edge Functions — no custom server run anywhere.
- **Project URL + anon key**: hardcoded in `app/lib/supabase_client.dart` — deliberate, not a leak. The anon/"publishable" key is meant to be embedded in client-side code; real access control happens through row-level security (below), not by keeping this key secret.
- **Edge Functions**: `supabase/functions/` in this repo. Deployed via the Supabase CLI (`supabase functions deploy <name> --project-ref vtndflbwyjhpxdmuxzlb`), not automatically on push — someone with a Supabase access token has to run the deploy by hand after merging a change to a function.
- **GitHub App private key**: stored as a Supabase secret (`GITHUB_APP_PRIVATE_KEY`), never in this repo, never in the frontend. Only the Edge Functions can read it.

## Database schema

Three tables (`supabase/migrations/0001_init.sql`, `0002_fix_upsert_rls.sql`):

- **`pull_requests`** — one row per PR DiffState has ever loaded. `owner`, `repo`, `number`, `title`, `url`. Unique on `(owner, repo, number)`.
- **`sections`** — one row per reviewable chunk of a diff. `pull_request_id` (FK), `file_path`, `stable_id` (hash of file path + normalized chunk text — an edited chunk gets a *new* stable_id, so it's treated as unreviewed rather than silently keeping a stale decision), `start_line`, `end_line`, `is_simple`. Unique on `(pull_request_id, stable_id)`.
- **`review_states`** — one row per (section, reviewer) decision. `section_id` (FK), `reviewer_id` (FK to `auth.users`), `status` (`lgtm` | `needs_changes` | `deferred`), `updated_at`. Unique on `(section_id, reviewer_id)`.
- **`ai_contexts`** — does not exist yet. Phase 11A (agent-context review UI, see `docs/changes/0010-agent-context-ui.md`) currently transports its data via a versioned `.diffstate/agent-context.json` file committed in the reviewed repo itself, not through Supabase at all — so no migration was needed to ship that. A real `ai_contexts` table is only needed once there's durable server-side storage/ingestion, which hasn't been designed yet.

**Row-level security**: `pull_requests` and `sections` are readable/writable (insert + update, not delete) by anyone signed in — they just describe PR/diff structure, not anyone's opinion. `review_states` is where privacy actually matters: a reviewer can only ever read or write their *own* rows (`auth.uid() = reviewer_id`) — deliberate (multi-reviewer visibility was decided against for now).

No table stores diff or file content — only metadata (hashes, line numbers, status). Actual code is always fetched live from GitHub, never persisted.

## Auth

- **Sign-in**: GitHub OAuth via Supabase Auth, requesting **zero scopes** — proves identity only, grants no repo access. Configured in the Supabase dashboard (Authentication → Providers), not in code.
- **Session persistence**: `app/lib/auth.dart`'s `restoreSession()` — the plain `package:supabase` client doesn't persist sessions on its own, so this app does it manually via `localStorage`. Any frontend page needs to call this before checking `supabase.auth.currentSession`.
- **Redirect allowlist**: Supabase only allows redirecting back to URLs explicitly approved in Authentication → URL Configuration. **Whenever the deployed frontend's URL changes (e.g. moving hosts), that new URL has to be added there, or sign-in breaks.**
- **Username**: `supabase.auth.currentUser.userMetadata['user_name']` holds the GitHub login once signed in — populated automatically by Supabase, nothing this app fetches separately.

## GitHub integrations — two separate ones, don't confuse them

1. **OAuth App** (via Supabase Auth) — the sign-in flow above. Zero scopes, identity only.
2. **GitHub App** ("DiffState Reviews", https://github.com/apps/diffstate-reviews) — separate, installed per-repo, used for anything requiring real repo access:
   - **Contents: Read** — file contents on repos it's installed on.
   - **Pull requests: Read & write** — read for private-repo PR data; write is what lets DiffState merge a PR.
   - Install URL: `https://github.com/apps/diffstate-reviews/installations/new`.
   - Secrets it needs: `GITHUB_APP_ID`, `GITHUB_APP_PRIVATE_KEY` (already set in Supabase).

Public repos never touch the GitHub App — read directly, unauthenticated, from the browser (60/hr rate limit vs. 5000/hr authenticated). The App is only involved for (a) private repos, or (b) merging, regardless of visibility.

## Edge Functions — deployed today

Both live behind Supabase's own auth check (Verify JWT, on by default) — a caller has to be signed in to DiffState before either runs.

### `github-app-pr-files`
Fetches a PR's changed files through the GitHub App's installation token.
- **Request**: `POST { owner, repo, number }`
- **Success (200)**: `{ files: [{ path, diffText: string | null }] }`
- **App not installed (404)**: `{ error: "not_installed", installUrl }`
- **Other failure (500)**: `{ error: string }`
- Dart caller: `GitHubAppAdapter.fetchPullRequestFiles`.
- **Known gap, now wanted by two frontend features (tree-sitter classification and agent-context manifest validation)**: doesn't return file content or a fetchable URL, only the diff patch. A newly-added file's full content can be reconstructed from the patch alone, but a *modified* file can't — the frontend's fallback for that (see `frontend.md`'s "Pull request file contract") is currently a dead end on private repos. Fixing this means the function itself fetching and returning trusted full content (the installation token can't safely reach the browser) — larger response payloads on big PRs, a real design question, not just copying the public-path pattern.

### `github-app-merge-pr`
Merges a PR through the GitHub App's installation token — the one write action DiffState can take.
- **Request**: `POST { owner, repo, number }`
- **Success (200)**: `{ merged: true }`
- **App not installed (404)**: `{ error: "not_installed", installUrl }`
- **GitHub refused the merge (its own status, e.g. 405 for conflicts)**: `{ error: "merge_failed", message }` — `message` is GitHub's own explanation, safe to show a reviewer directly.
- **Other failure (500)**: `{ error: string }`
- Dart caller: `GitHubAppAdapter.mergePullRequest` → `GitHubAppNotInstalled` / `PullRequestNotMergeable` / a plain exception.
- **Requires the App's Pull requests permission to be Read & write** (done as of 2026-08-29) — if it's ever read-only again, every attempt fails with `merge_failed`, not a crash.
- Built, deployed, not yet merged into `master` as its own PR (branch `feat/merge-from-diffstate`) — blocked on nothing backend-side anymore, just needs a real click-through test.

### `_shared/github_app.ts`
Not callable directly — the App JWT / installation-token handshake, shared by both functions above. `getInstallationToken(owner, repo)` → a token, or `null` if the App isn't installed there. Any new function acting through the GitHub App should use this instead of reimplementing it.

## Edge Function specified by the frontend, not built yet

### `github-app-pull-requests` — next concrete backend task

The frontend (`app/lib/adapters/github_app_pull_request_feed.dart`) is already wired to call this and parses its response (`parsePrivatePullRequestFeed` in `pull_request_feed_contract.dart`) — it just gets `PrivatePullRequestFeedUnavailable` today because the function doesn't exist. Once deployed to this exact shape, the dashboard picks it up automatically, no frontend change needed:

- **Request**: `POST { owner: string, repo: string }`
- **Success (200)**: `{ pullRequests: [{ number: int, title: string, updatedAt: ISO-8601 UTC string, authorLogin: string, requestedReviewerLogins: string[] }] }`, every open PR, paginated, newest-updated first
- **App not installed (404)**: `{ error: "not_installed", installUrl: string }`
- Should distinguish invalid input (400), unauthenticated (401), unauthorized (403), not installed (404), upstream failure (5xx) — per `frontend.md`'s stated contract
- Never return an installation token

Straightforward to build: same `GET /repos/{owner}/{repo}/pulls?state=open&sort=updated&direction=desc` call the public path already makes (`GitHubAdapter.fetchOpenPullRequests`), just with `getInstallationToken` from `_shared/github_app.ts` supplying the auth header instead of no auth.

## Public REST calls the frontend makes directly (no Edge Function involved)

For public repos, straight from the browser, unauthenticated:
- `GET /repos/{owner}/{repo}/pulls/{number}/files` — changed files + diffs
- `GET /repos/{owner}/{repo}/pulls` — every open PR, with author + requested reviewers (backs the dashboard)
- Each changed file's `raw_url` (from the files response above) — full content, used by tree-sitter classification and (for public repos) agent-context manifest validation

## Phase 11 (AI context capture) — current split

The frontend contract and UI (phase 11A, PR #10) are done — see `docs/changes/0010-agent-context-ui.md` and `frontend.md`'s "Agent context contract". A capture tool (phase 11B, `capture/`, see `docs/changes/0011-agent-context-capture-cli.md`) now produces real `.diffstate/agent-context.json` manifests from a real Claude Code session transcript — provenance and disagreement are computed from a real diff against the file's current content, not guessed. Both phases deliberately need **no backend work** to run: the sidecar file committed alongside the code is the whole transport. What's still genuinely open, backend-side, if this goes further:
- A real `ai_contexts` table + migration (schema not designed) — only needed once there's a reason for durable server-side storage beyond the sidecar file.
- Some way for a *modified* private-repo file's manifest to be validated with trusted content (same underlying gap as `github-app-pr-files` above).
- `capture/` only supports Claude Code right now, and only within one repo checkout at a time — no server-side ingestion, no other agents. The parser/builder split in that package exists specifically so a second agent could be added without a rework, but nothing else is wired up yet.
- "Code the human never actually looked at" isn't in the manifest schema at all yet — a cross-team schema question (`app/lib/agent_context.dart`), not a backend gap.

## Not done yet, no frontend dependency on it either

- Private-repo tree-sitter classification content (same root cause as the `github-app-pr-files` gap above, just a different consumer).
