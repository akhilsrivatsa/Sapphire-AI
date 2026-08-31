# Backend — what exists, and the contract the frontend relies on

Snapshot of the backend side, kept up to date as it changes. Pairs with `frontend.md` (owned by the frontend side — see its "Repository module boundaries" section in `DESIGN.md` for how the two are meant to stay independently deployable). This doc is narrower than `DESIGN.md`/`PROGRESS.md`: what's actually built, and the exact shapes the frontend can depend on.

## Where things live

- **Supabase project**: `vtndflbwyjhpxdmuxzlb` (dashboard: https://supabase.com/dashboard/project/vtndflbwyjhpxdmuxzlb). Postgres + auto-generated REST API + Auth + Edge Functions — no custom server run anywhere.
- **Project URL + anon key**: hardcoded in `app/lib/supabase_client.dart` — deliberate, not a leak. The anon/"publishable" key is meant to be embedded in client-side code; real access control happens through row-level security (below), not by keeping this key secret.
- **Edge Functions**: `supabase/functions/` in this repo. Deployed via the Supabase CLI (`supabase functions deploy <name> --project-ref vtndflbwyjhpxdmuxzlb`), not automatically on push. The workspace function must be deployed whenever its source changes.
- **GitHub App private key**: stored as a Supabase secret (`GITHUB_APP_PRIVATE_KEY`), never in this repo, never in the frontend. Only the Edge Functions can read it.

## Database schema

The database schema is managed by the files in `supabase/migrations/`:

- **`pull_requests`** — one row per PR SapphireAI has ever loaded. `owner`, `repo`, `number`, `title`, `url`. Unique on `(owner, repo, number)`.
- **`sections`** — one row per reviewable chunk of a diff. `pull_request_id` (FK), `file_path`, `stable_id` (hash of file path + normalized chunk text — an edited chunk gets a *new* stable_id, so it's treated as unreviewed rather than silently keeping a stale decision), `start_line`, `end_line`, `is_simple`. Unique on `(pull_request_id, stable_id)`.
- **`review_states`** — one row per (section, reviewer) decision. `section_id` (FK), `reviewer_id` (FK to `auth.users`), `status` (`lgtm` | `needs_changes` | `deferred`), `updated_at`. Unique on `(section_id, reviewer_id)`.
- **`ai_contexts`** / **`ai_context_activities`** / **`ai_context_evidence`** — real storage for captured agent context, added 2026-08-29 to replace the git-committed `.diffstate/agent-context.json` sidecar phase 11A/11B used to prove the concept out (see "Phase 11" below for why that file has no access control and shouldn't be the permanent transport). Mirrors the exact shape `app/lib/agent_context.dart` already defines. Matched to a diff section by `(pull_request_id, file_path, start_line)` — the same file-path-plus-optional-start-line scheme the sidecar manifest already uses — rather than `section_id`, since a capture tool may run before anyone has opened that PR in SapphireAI and created any `sections` rows for it. **Created, not yet read or written by any code** — see "Phase 11" below.
- **`profiles`** — one owner-scoped row per Supabase Auth user. In addition
  to GitHub display metadata, it stores `plan`, the 14-day trial window, and a
  selected repository owner/name pair. The selected repository is only a UI
  preference; repository authorization is always recomputed through GitHub.

**Row-level security**: `profiles` is owner-only for select, insert, and update.
`pull_requests`, `sections`, and `ai_contexts`/`ai_context_activities`/
`ai_context_evidence` are readable/writable (insert + update, not delete) by
anyone signed in — they describe PR/diff/agent-context structure, not anyone's
private opinion. `review_states` is where privacy actually matters: a reviewer
can only ever read or write their *own* rows (`auth.uid() = reviewer_id`) —
deliberate (multi-reviewer visibility was decided against for now). Agent
context follows the `sections` pattern, not `review_states`', because it
describes how the PR was built — a shared, PR-level fact every reviewer should
see the same version of — not a personal opinion.

No table stores diff or file content — only metadata (hashes, line numbers, status). Actual code is always fetched live from GitHub, never persisted.

## Auth

- **Sign-in**: GitHub OAuth via Supabase Auth, requesting `read:org`. This verifies organization membership and lets GitHub return public repositories the viewer can already access. Private repository content remains unavailable to this token because the frontend deliberately does not request the broad `repo` OAuth scope.
- **Session persistence**: `app/lib/auth.dart` initializes auth once before
  routing. The plain `package:supabase` client does not persist sessions on its
  own, so the app stores the session in `localStorage`. It also retains the
  GitHub provider token across Supabase access-token refreshes because refreshed
  session responses may omit it and `github-app-workspace` still needs it to
  verify the GitHub viewer.
- **OAuth callback**: every route, including `/`, exchanges the PKCE `code`
  before choosing the page and then removes one-time auth parameters from the
  URL. The provider callback remains
  `https://vtndflbwyjhpxdmuxzlb.supabase.co/auth/v1/callback`; frontend return
  URLs must be present in the Supabase redirect allowlist.
- **Redirect allowlist**: Supabase only allows redirecting back to URLs explicitly approved in Authentication → URL Configuration. **Whenever the deployed frontend's URL changes (e.g. moving hosts), that new URL has to be added there, or sign-in breaks.**
- **Username**: `supabase.auth.currentUser.userMetadata['user_name']` holds the GitHub login once signed in — populated automatically by Supabase, nothing this app fetches separately.

## GitHub integrations — two separate ones, don't confuse them

1. **OAuth App** (via Supabase Auth) — identifies the viewer, verifies their organization memberships, and discovers public repositories they own or collaborate on with `read:org`.
2. **GitHub App** ("DiffState Reviews", https://github.com/apps/diffstate-reviews) — separate, installed per-repo, used for anything requiring real repo access:
   - **Contents: Read** — file contents on repos it's installed on.
   - **Pull requests: Read & write** — read for private-repo PR data; write is what lets SapphireAI merge a PR.
   - Install URL: `https://github.com/apps/diffstate-reviews/installations/new`.
   - Secrets it needs: `GITHUB_APP_ID`, `GITHUB_APP_PRIVATE_KEY` (already set in Supabase).

Authenticated workspaces merge two live GitHub sources: public repositories visible to the signed-in OAuth identity and private/public repositories granted to matching GitHub App installations. App-installed entries win during deduplication. Individual public PR routes can still use the browser fallback.

## Edge Functions — deployed today

All live behind Supabase's JWT check. Security-sensitive functions should also
validate the caller against `/auth/v1/user`; a public `apikey` alone is not an
authenticated SapphireAI user.

### `github-app-workspace`

Returns the signed-in viewer's authorized GitHub App workspace. The browser
sends the GitHub OAuth provider token in `x-github-token`; the function verifies
the viewer through `/user`, loads `/user/orgs` and the viewer's public
`/user/repos`, intersects verified account owners with the App's installations,
and only then mints installation tokens.

- **Request**: authenticated `POST` with no body.
- **Success (200)**: `{ viewerLogin, grantedScopes, installUrl, accounts, repositories, pullRequests, warnings }`; the exact field contract is in `frontend.md`.
- **Reconnect required (401)**: missing or invalid GitHub provider token.
- **Upstream failure (502)**: GitHub or installation enumeration failed.
- Public collaborator and organization repositories are grouped by owner even
  when that owner has no matching App installation. Those accounts return
  `accessKind: "shared"`, `installed: false`, and a non-zero
  `repositoryCount`; the frontend keeps them selectable and explains that the
  owner controls private access.
- Accounts with neither public repositories nor an installation return
  `installed: false` and `repositoryCount: 0`, allowing the frontend to present
  a Connect action.
- A personal installation is visible only to that same GitHub login. An
  organization installation is visible only when the viewer is a verified
  member of that organization.
- For an installation owned by another personal account or an organization
  where the viewer is an outside collaborator, the function checks the
  viewer's permission on every installed repository. Only repositories where
  GitHub confirms readable collaborator access are returned.
- The GitHub numeric id returned by `/user` must match the GitHub identity on
  the authenticated Supabase user, preventing provider-token substitution.
- The backend never persists or logs provider tokens. Installation tokens are
  never stored, logged, or returned to the browser.
- A private repository shared by an outside owner is discoverable only when
  that owner has installed the App on the repository and GitHub confirms the
  viewer's collaborator permission. A future GitHub App user access token
  should replace the installation scan as the customer count grows.

### `github-app-pr-files`
Fetches a PR's changed files through the GitHub App's installation token.
- **Request**: `POST { owner, repo, number }`
- **Success (200)**: `{ files: [{ path, diffText: string | null, rawContent: string | null }] }`
- **App not installed (404)**: `{ error: "not_installed", installUrl }`
- **Other failure (500)**: `{ error: string }`
- Dart caller: `GitHubAppAdapter.fetchPullRequestFiles`.
- **`rawContent` (added 2026-08-30)**: each non-removed file's full content at the PR's head sha, fetched by the function itself through GitHub's contents API (the installation token can't safely reach the browser, unlike the public path's plain URL) — concurrently across all changed files, not sequentially. Null on a per-file failure (binary, too large) rather than failing the whole request. This is what makes tree-sitter classification and agent-context manifest validation work on private repos at all — see `docs/changes/0013-private-repo-content-and-code-kind-filter.md`.

### `github-app-merge-pr`
Merges a PR through the GitHub App's installation token — the one write action SapphireAI can take.
- **Request**: `POST { owner, repo, number }`
- **Success (200)**: `{ merged: true }`
- **App not installed (404)**: `{ error: "not_installed", installUrl }`
- **GitHub refused the merge (its own status, e.g. 405 for conflicts)**: `{ error: "merge_failed", message }` — `message` is GitHub's own explanation, safe to show a reviewer directly.
- **Other failure (500)**: `{ error: string }`
- Dart caller: `GitHubAppAdapter.mergePullRequest` → `GitHubAppNotInstalled` / `PullRequestNotMergeable` / a plain exception.
- **Requires the App's Pull requests permission to be Read & write** (done as of 2026-08-29) — if it's ever read-only again, every attempt fails with `merge_failed`, not a crash.
- Built, deployed, not yet merged into `master` as its own PR (branch `feat/merge-from-diffstate`) — blocked on nothing backend-side anymore, just needs a real click-through test.

### `github-app-pull-requests`
Lists every open PR in one repo through the GitHub App's installation token — the private-repo equivalent of `GitHubAdapter.fetchOpenPullRequests`.
The frontend uses this deployed function as the exact-repository fallback when the public GitHub API returns 404.
- **Request**: `POST { owner: string, repo: string }`
- **Success (200)**: `{ pullRequests: [{ number: int, title: string, updatedAt: ISO-8601 UTC string, authorLogin: string, requestedReviewerLogins: string[] }] }`, newest-updated first, paginated internally
- **App not installed (404)**: `{ error: "not_installed", installUrl: string }`
- **Other failure (500)**: `{ error: string }`
- Dart caller: `GitHubAppPullRequestFeed.fetchOpenPullRequests` (`app/lib/adapters/github_app_pull_request_feed.dart`, from PR #11) — was already wired to call this and getting `PrivatePullRequestFeedUnavailable` before this function existed. Deployed 2026-08-30, verified directly against this repo's own PR list.
- This, together with the `rawContent` addition above, is what "sign in and use SapphireAI on any repo you've installed the App on" actually needed — see `docs/changes/0013-private-repo-content-and-code-kind-filter.md` for the access-model decision (self-serve App install, not a broader OAuth scope).

### `_shared/github_app.ts`
Not callable directly — the App JWT / installation-token handshake, shared by every function above. `getInstallationToken(owner, repo)` → a token, or `null` if the App isn't installed there. Any new function acting through the GitHub App should use this instead of reimplementing it. (This existed once before, on the still-unmerged `feat/merge-from-diffstate` branch — recreated here rather than left duplicated a third time; see the 0013 doc.)

## Public REST calls the frontend makes directly (no Edge Function involved)

For public repos, straight from the browser, unauthenticated:
- `GET /repos/{owner}/{repo}/pulls/{number}/files` — changed files + diffs
- `GET /repos/{owner}/{repo}/pulls` — every open PR, with author + requested reviewers (backs the dashboard)
- Each changed file's `raw_url` (from the files response above) — full content, used by tree-sitter classification and agent-context manifest validation. Private repos get equivalent content inline from `github-app-pr-files`'s `rawContent`, not a URL.

## Phase 11 (AI context capture) — current state

All three sub-phases are done: frontend contract + UI (11A, PR #10, `docs/changes/0010-agent-context-ui.md`), a capture tool (11B, `capture/`, `docs/changes/0011-agent-context-capture-cli.md`), and real storage (11C, `docs/changes/0012-agent-context-supabase-storage.md`). `capture/` writes to `ai_contexts`/`ai_context_activities`/`ai_context_evidence` using the Supabase service role key; `app/lib/review_page.dart` reads from there for any real PR with persistence on, via `app/lib/agent_context_supabase.dart`.

The original git-committed `.diffstate/agent-context.json` sidecar — which had **no access control at all**, a real problem once a real captured prompt (not a fixture) got pushed as part of testing 11B — is now only a fallback, used solely by preview mode (`?preview=1`, which skips persistence by design and so has no `pull_request_id` to key a Supabase read off).

Still open:
- `capture/` only supports Claude Code right now. The parser/builder split in that package exists so a second agent could be added without a rework, but nothing else is wired up.
- "Code the human never actually looked at" isn't in the schema yet — a cross-team schema question, not just a backend gap.
- The capture tool's write path isn't atomic (delete-then-insert across two HTTP calls) — fine for one person running it locally, not safe for concurrent runs (e.g. from CI) without more work.
- Real access control was verified structurally (RLS is on, policies match the `sections` pattern) but not yet exercised end-to-end as an actual signed-in reviewer in a browser — worth doing before trusting it fully.

## Not done yet

- **Multi-tenant capture**: `capture/` currently writes using the Supabase *service role key* (bypasses RLS entirely) and reads local session files from whoever's machine runs it — fine for one person, not something to hand out if other users are ever meant to run their own captures. Making this safe for multiple people needs real per-user auth in the capture tool (not a shared secret) before it's extended beyond one person's own sessions.
