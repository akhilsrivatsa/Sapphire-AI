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
- **`capture_tokens`** — added 2026-09-04, personal tokens for the AI-context capture pipeline (`user_id` FK, `token_hash` — only the hash is ever stored, `label`, `created_at`, `last_used_at`, `revoked_at`). Replaces handing the capture CLI (and, eventually, an IDE extension) the service-role master key directly — see `create-capture-token`/`capture-context` below. RLS here is narrower than `ai_contexts`: a user's own tokens are private to them (`auth.uid() = user_id`), not a shared PR-level fact.
- **`pr_splits`** / **`pr_split_groups`** / **`pr_split_group_files`** — added 2026-09-03, caches the result of "split this PR" (see the `split-pr` Edge Function below). `pr_splits` is one row per PR (`pull_request_id`, unique, plus `overall_summary` — a whole-PR summary, added in a same-day follow-up migration after the first version shipped without one), `pr_split_groups` is one row per proposed group (`pr_split_id` FK, `position`, `title`, `summary`), `pr_split_group_files` is one row per file in a group (`pr_split_group_id` FK, `file_path`). Normalized into child tables rather than one JSON column, same reasoning as `ai_context_activities`/`ai_context_evidence`. Recomputing a split deletes the old `pr_splits` row (cascading to its children) and inserts fresh ones, rather than upserting, since a recompute can produce a different number of groups.

**Row-level security**: `profiles` is owner-only for select, insert, and update.
`pull_requests`, `sections`, `ai_contexts`/`ai_context_activities`/
`ai_context_evidence`, and `pr_splits`/`pr_split_groups`/`pr_split_group_files`
are readable/writable by anyone signed in — they describe PR/diff/agent-context/
split structure, not anyone's private opinion. (The `pr_splits` family also
allows delete, unlike the append-only `ai_contexts` family, since recomputing a
split needs to replace the old one.) `review_states` is where privacy actually
matters: a reviewer can only ever read or write their *own* rows
(`auth.uid() = reviewer_id`) — deliberate (multi-reviewer visibility was
decided against for now). Agent context and PR splits both follow the
`sections` pattern, not `review_states`', because they describe the PR itself —
a shared, PR-level fact every reviewer should see the same version of — not a
personal opinion.

No table stores diff or file content — only metadata (hashes, line numbers, status). Actual code is always fetched live from GitHub, never persisted.

## Auth

- **Sign-in**: GitHub OAuth via Supabase Auth, requesting `read:org repo`.
  `read:org` supports workspace membership discovery. `repo` is used only for
  human-attributed PR review, update-branch, and merge actions. Read-side
  private repository access still prefers the scoped GitHub App installation.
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

1. **OAuth App** (via Supabase Auth) — identifies the viewer, verifies their
   organization memberships, discovers repositories, and submits write actions
   as that human with `read:org repo`.
2. **GitHub App** ("DiffState Reviews", https://github.com/apps/diffstate-reviews) — separate, installed per-repo, used for scoped repository reads:
   - **Contents: Read** — file contents on repos it's installed on.
   - **Pull requests: Read & write** — read for private-repo PR data. New human
     actions do not use the App token even though the existing installation has
     write permission.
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
- **Success (200)**: `{ viewerLogin, grantedScopes, oauthScopeMetadataAvailable, installUrl, accounts, repositories, pullRequests, warnings }`; the exact field contract is in `frontend.md`. Empty scope metadata is valid for a GitHub App user token and must not trigger reconnect.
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
- **`rawContent` (added 2026-08-30)**: each non-removed file's full content at the PR's head sha, fetched by the function itself through GitHub's contents API (the installation token can't safely reach the browser, unlike the public path's plain URL) — concurrently across all changed files, not sequentially. Null on a per-file failure (binary, too large) rather than failing the whole request. This is what makes agent-context manifest validation work on private repos at all — see `docs/changes/0013-private-repo-content-and-code-kind-filter.md` (the code-kind filter it also mentions was tree-sitter-based and has since been removed, see "Removed" below).

### `github-pr-control`

Provides the live GitHub control plane for one PR.

- **Authentication**: requires a valid SapphireAI bearer token and the GitHub
  provider token in `x-github-token`. The function verifies that `/user`'s
  numeric GitHub id matches the GitHub identity on the Supabase Auth user.
- **Read token**: GitHub App installation token when installed, otherwise the
  viewer token for a public repository.
- **Write token**: always the verified viewer OAuth token. This makes GitHub
  attribute approvals, change requests, branch updates, and merges to the
  human reviewer rather than the SapphireAI App.
- **Status request**: `POST { action: "status", owner, repo, number }`.
- **Mutations**: `review` with `APPROVE` or `REQUEST_CHANGES`, `update_branch`,
  and `merge`; every mutation requires the current 40-character
  `expectedHeadSha`. Merge also requires an allowed `mergeMethod`.
- **Snapshot**: PR identity, viewer capability, checks/statuses, branch
  protection requirements when visible, latest effective reviews, requested
  reviewers, merge blockers, allowed merge methods, and the open branch stack.
- **Stack policy**: same-repository PRs are linked by `child.base.ref ==
  parent.head.ref`. An open downstack PR blocks merging the current PR.
- **Safety**: the function never persists or logs either GitHub token. A stale
  SHA returns `409 head_changed`; an explicit OAuth scope set missing repository
  write access returns a reconnect state. Empty scope metadata is treated as
  unknown because GitHub App user tokens do not use OAuth scopes, so GitHub's
  mutation response remains authoritative. GitHub rule failures remain
  explicit rather than being bypassed.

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

### `_shared/llm.ts`
Not callable directly — provider-neutral structured-JSON generation, shared by `classify-pr` and `explain-block`. Added 2026-08-31 after discovering Gemini's free tier caps `gemini-3.6-flash` at **20 requests/day, per project** (a hard daily quota, not a burst limit — found live, mid-testing, via the real error from Gemini's API). That's unusably low to develop against, so this makes the provider swappable via the `LLM_PROVIDER` secret (`"gemini"` or `"groq"`, defaults to `"gemini"`) rather than hardcoding one vendor.
- Callers pass one request shape (`systemInstruction`, `prompt`, `schemaName`, `schema` — `schema` in this file's own small provider-neutral `JsonSchema` type) and get back the already-parsed JSON response, regardless of which provider actually served it. `classify-pr` and `explain-block` never import `npm:@google/genai` or call Groq directly — this is the one place either vendor's real shape is allowed to leak into.
- **Gemini path**: `npm:@google/genai`, needs `GEMINI_API_KEY`. `toGeminiSchema` converts the neutral schema into Gemini's `Type`-enum Schema format.
- **Groq path**: raw `fetch` against Groq's OpenAI-compatible `https://api.groq.com/openai/v1/chat/completions`, needs `GROQ_API_KEY`. Model defaults to `openai/gpt-oss-20b`. `toGroqJsonSchema` converts the neutral schema into standard JSON Schema, automatically marking every property `required` and setting `additionalProperties: false` on every object — both mandatory for Groq/OpenAI "strict" structured-output mode; optionality is expressed by making a field's type nullable (`['string', 'null']`), not by omitting it.
- Both paths throw one of five typed errors (`LlmNotConfigured`, `LlmAuthError`, `LlmRateLimited`, `LlmApiError`, `LlmParseError`) that the calling function maps to the same HTTP status/error-code shape regardless of provider.
- **`maxPromptChars()`**: a provider-aware character budget, not one fixed constant. Gemini gets 100,000 (its free tier is stingy on *request count*, generous on context window). Groq gets 20,000 — found live: `openai/gpt-oss-20b`'s free tier caps at **8,000 tokens/minute**, and a single real 83,550-character file blew straight through that in one request. Callers (`classify-pr`, `explain-block`) are responsible for actually applying this budget to what they send.
- **`windowedNumberedContent()`**: numbers every line by its real position in the file, then — only if the full numbered file exceeds the budget — keeps a window centered on the caller's selection instead of cutting from the top. Numbering happens *before* windowing so a kept line's number always matches its real position (a window numbered on its own would restart at 1 and silently lie about which lines the model is looking at). Used by `explain-block`; `classify-pr` spends the same budget differently (see below).
- Unit tested (`_shared/llm_test.ts`, 13 tests: both schema converters plus `windowedNumberedContent`'s boundary cases) — verified with real Deno tooling (`npx deno-bin fmt/lint/check/test`, all clean) since this session's shell has no `deno` on `PATH` directly, only reachable via `npx`.
- **Known real limitation, found live**: Groq's free `openai/gpt-oss-20b` is unreliable at generating valid strict-mode JSON for `classify-pr`'s large, deeply-nested schema on a real, sizeable file (`json_validate_failed`, empty `failed_generation`, reproduced against two different real PRs in this repo, plus a third real-world PR in another repo) — likely worsened by `classify-pr` truncating from the start of a file rather than windowing, which can hand the model a file cut off mid-function. Gemini handles the identical files correctly. `explain-block` (simpler, flatter schema) is reliable on Groq even on large files, verified after the windowing fix. Not chased further — Groq is meant to unblock testing, not be the guaranteed permanent choice; documented here rather than fixed, per direct discussion.
- **Lockfiles are excluded from classification entirely** (`isLockfile` in `code_classification_contract.dart`, checked in `code_classification.dart` before a file is even added to the request) — found live: a real PR with a 1.6MB `package-lock.json` blew a `classify-pr` request past Groq's per-request token budget on its own (`Requested 9475, Limit 8000`), even with the file-content budget already capped, because JSON-heavy content tokenizes far more densely than the source code the budget was calibrated against. Lockfiles also aren't reviewable source code in the first place — no meaningful classification or "may relate to" links belong on one anyway.

### `classify-pr` (2026-08-31, deployed, **no longer called by the frontend as of 2026-09-01**)
Structural classification for a PR's changed files — what kind of code each part is (`function` / `class` / `variable` / `branch` / `loop`) and a within-PR call graph. Its Dart caller (`app/lib/code_classification.dart`) was deleted along with the eager, PR-wide classification approach it powered — see "Removed" below for why. Left deployed rather than deleted (deleting a live function is a separate, deliberate action), but nothing invokes it anymore. Kept here for reference in case a future on-demand, selection-scoped version reuses the same request/response shape.
- **Request**: `POST { files: [{ path: string, content: string }] }` — no GitHub-specific code in this function.
- **Success (200)**: `{ files: [{ path, definitions: [{ name, kind, startLine, endLine }], references: [{ name, line }] }] }`.
- **Not configured (501)** / other failures: same shape as `explain-block` below.
- Spent `maxPromptChars()` across every changed file *combined*, not per file — see `docs/changes/0026-provider-aware-prompt-budget.md` and `0029-exclude-lockfiles-from-classification.md` for the real budget-overflow bugs found and fixed here before the whole eager approach was ultimately retired for a deeper reliability limitation (`0030-selection-based-explain.md`).

### `explain-block` (2026-08-31, deployed; state-trace mode removed 2026-09-01)
Explains one selected block of a diff, on demand — the primary "understand this code" interaction from the "Planned" section's Phase A, and the "no unsolicited output" rule in practice: nothing runs until a reviewer clicks. Also returns a risk assessment (Phase A's "flagging complicated/risky code paths" — folded into this same call rather than a separate button, since it's the same trigger and the same on-demand rule). Same `_shared/llm.ts` provider selection as `classify-pr`.
- **Request**: `POST { filePath: string, content: string, startLine: number, endLine: number }` — full file content sent directly by the frontend, fetched lazily only for the file a reviewer actually clicked "Explain" on (never eagerly for every file, unlike `classify-pr`).
- **Success (200)**: `{ explanation: string, notableVariables: string[], risk: { level: "low"|"medium"|"high", reason: string } }`. `notableVariables` names are meant to be handed to `find-usage` below, not traced inline anymore.
- **Not configured (501)** / **other failures**: same shape as `classify-pr` above.
- Dart caller: `ExplainBlockClient` (`app/lib/explain_block.dart`). Response parsing lives in `app/lib/explain_block_contract.dart`, same no-Supabase-import pattern, unit tested (`app/test/explain_block_contract_test.dart`).
- Uses `windowedNumberedContent()` (`_shared/llm.ts`) to build its prompt — the reviewer's selected lines are always kept in full, with as much surrounding context as the provider's budget allows, rather than truncating from the top of the file. Found live: with the old from-the-top truncation, a selection deep in a large file could fall entirely outside what the model ever saw.
- The system instruction explicitly guards against risk-inflation ("most code is low risk... don't inflate risk to seem thorough") — live-verified under Groq that this doesn't over-suppress real signal: correctly rated a trivial string-interpolation function "low" and a genuine time-of-check-to-time-of-use race condition "high", naming the exact mechanism in the reason. A subtler case (a cache that clears entirely on overflow instead of evicting) came back "low" where a stricter reviewer might call it "medium" — real model-calibration behavior, not a code bug, worth knowing about rather than assuming the label is always exactly right.
- Live-verified against real Gemini calls, and against real Groq calls including the exact large file that failed before the windowing fix.
- Used to also handle a `variableName`-triggered "state trace" (hypothetical example scenarios for how a variable changes). Removed 2026-09-01 — it asked the model to invent scenarios rather than look at real code. Replaced by `find-usage` below. See `docs/changes/0033-show-usage.md`.

### `find-usage` (2026-09-01, deployed)
Explains how one variable/identifier is actually used across a PR's changed files, on demand — the "show me how this variable is being used" action, and the grounded replacement for `explain-block`'s old hypothetical state trace. This function does **not** search anything itself: the frontend already found every real line the name appears on (`findUsages` in `app/lib/usage_search.dart` — a plain word-boundary text search across the PR's already-rendered diffs, not an LLM call, so it's instant, free, and always grounded) and sends just those small matched lines here. This function's only job is to explain, in order, how the value/state actually flows across them.
- **Request**: `POST { variableName: string, usages: [{ filePath: string, line: number, snippet: string }] }` — at most 30 usages (the frontend caps its own search at 20, this is a defensive re-check).
- **Success (200)**: `{ usages: [{ filePath, line, note }], flowSummary: string }`. Each returned usage echoes back its own `filePath`/`line` so the frontend can match notes back to matches reliably rather than relying on array order.
- **Not configured (501)** / **other failures**: same shape as `explain-block` above.
- If the frontend's search finds zero real usages, it never calls this function at all — nothing for the LLM to explain, and every LLM call spends real, scarce quota (Gemini's free tier caps at 20 requests/day).
- Sending only the matched lines (not whole files) is deliberate: whole-file content for every changed file is exactly what blew past Groq's per-request token budget in the earlier eager `classify-pr` design. Pre-filtering client-side keeps this request small regardless of how large the PR's files are.
- Dart caller: `FindUsageClient` (`app/lib/find_usage.dart`). Response parsing lives in `app/lib/find_usage_contract.dart`, same no-Supabase-import pattern, unit tested (`app/test/find_usage_contract_test.dart`). Search logic (`findUsages`, and the shared `numberedRealDiffLines` line-numbering helper it's built on) is unit tested in `app/test/usage_search_test.dart`.
- Clicking a usage result in the UI scrolls to and briefly highlights the real line in the diff (`_highlightDiffLine` in `review_page.dart`, `.diff-line-highlighted` in `styles.css`) — works because every match `findUsages` returns is guaranteed to correspond to a real `data-line` element already in the rendered diff (it only searches lines the diff actually renders, never unchanged parts of a file outside any hunk).

### `dry-run-trace` (2026-09-03, deployed)
Simulates one selected block running against sample input values, on demand — the "Dry run" toolbar action, and the *simulated* half of the "live debugger" idea flagged (but left unscoped) below. Explicitly **not real code execution** — there's no sandboxed runtime for arbitrary PR code here, and that's a much larger, separate infrastructure project. The model narrates what each meaningful line does and what every tracked variable's value becomes; the frontend labels every result as a simulation.
- **Request**: `POST { filePath: string, content: string, startLine: number, endLine: number, inputsText?: string }`. `inputsText` is deliberately freeform (e.g. `"amount = '12.50', count = 3"`) rather than a structured map — the model itself interprets whatever the reviewer typed, however phrased, rather than requiring one exact syntax client-side. Omitted/empty means "invent your own plausible sample inputs."
- **Success (200)**: `{ inputs: [{ name, value }], steps: [{ line, note, variables: [{ name, value }] }] }` — the whole step sequence in one response, at most 12 steps. The frontend's "Next"/"Prev" buttons walk this array client-side; they never re-call the function. `inputs` echoes back what was actually used, whether reviewer-provided or invented, so the UI can show it.
- **Not configured (501)** / **other failures**: same shape as `explain-block` above.
- Dart caller: `DryRunClient` (`app/lib/dry_run.dart`). Response parsing lives in `app/lib/dry_run_contract.dart`, same no-Supabase-import pattern, unit tested (`app/test/dry_run_contract_test.dart`).
- Unlike `explain-block`/`find-usage`, clicking "Dry run" in the toolbar doesn't fetch anything by itself — it only opens the panel's sample-input form. The actual request only fires once the reviewer clicks "Run" (with whatever they typed) or "Generate sample data" (forces invented inputs). This is the one on-demand action that genuinely needs reviewer input before there's anything useful to ask the model.
- Uses the same `windowedNumberedContent()`/`maxPromptChars()` budget-aware prompt construction as `explain-block`.

### `split-pr` (2026-09-03, deployed)
Proposes splitting a PR's changed files into smaller, independently reviewable logical groups — Phase D from the roadmap below ("auto-split a big PR into an ordered story"), built ahead of Phases B/C at the user's direction. These groups are purely an internal SapphireAI concept: **nothing here is ever pushed back to GitHub as real pull requests.**

Unlike every other on-demand action above, this genuinely needs to see the *whole* PR's shape to propose a sensible grouping — it can't be scoped down to one selection. That makes it structurally closer to the eager, whole-PR `classify-pr` approach that kept failing in practice (see "Removed" below: token-budget overflows, a lockfile blowing the budget on its own, a schema-complexity ceiling). The fix: **never send full file content.** Only file paths plus cheap change-size stats (added/removed line counts) and hunk-header trailing context (e.g. the `class Foo {` part of `@@ -10,5 +10,7 @@ class Foo {`) — computed client-side from diffs already loaded, via `summarizeDiff()` in `app/lib/diff.dart`. This keeps the prompt's size a function of how many files changed, not how large those files are, which is what actually caused every prior overflow.

- **Request**: `POST { files: [{ path: string, additions: number, deletions: number, hunkContexts?: string[], aiHint?: string }], overallGoalHints?: string[] }`. Capped at 200 files server-side as a defensive re-check (the frontend doesn't currently truncate before sending, since even a large file count stays small at this per-file size). `aiHint`/`overallGoalHints` are optional, real captured AI agent context (Phase 11) — a file's captured outcome summary and the PR's distinct captured prompts, built client-side by `_aiHintByFilePath()`/`_overallGoalHints()` in `review_page.dart` from `_agentContextBySectionId` (already loaded, no new fetch). Empty for the common case of a PR with no captured agent context.
- **Success (200)**: `{ overallSummary: string, groups: [{ title: string, summary: string, filePaths: string[] }] }` — `overallSummary` is a whole-PR summary written before the split happens, grounded in the agent-context hints above when provided, so the Split tab reads as "here's what this PR does" followed by "here's the pieces, in the order to review them," not just an unordered list of pieces with no framing. At most 8 groups, ordered as the recommended review sequence (foundational changes first). The model picks one of two shapes itself: non-overlapping clusters for a PR bundling unrelated concerns, or overlapping depth passes (its own layer names — shape, then core logic, then integration/callers) for a PR building one feature end-to-end, where a file can legitimately land in more than one group. Every input file is asked to appear in at least one group; `fillMissingFiles()` deterministically re-checks this and appends a fallback "Other changes" group for anything missed — found live, the model doesn't reliably comply on its own (a real test dropped 4 of 7 input files).
- **Not configured (501)** / **other failures**: same shape as `explain-block` above.
- Dart caller: `SplitPrClient` (`app/lib/pr_split_client.dart`). Response parsing lives in `app/lib/pr_split_contract.dart`, unit tested (`app/test/pr_split_contract_test.dart`); `summarizeDiff()` is unit tested in `app/test/diff_test.dart`.
- **Cached, not on-demand-only**: a reviewer explicitly clicks "Split this PR" (never automatic), and the result — including `overall_summary`, a column on `pr_splits` — is saved to `pr_splits`/`pr_split_groups`/`pr_split_group_files` (`app/lib/pr_split_persistence.dart`) so reopening the same PR — by the same or a different reviewer — shows the same split instead of paying for a fresh LLM call every time. "Recompute" explicitly replaces it.
- Frontend surface: a new "Split" tab in the review workspace (`ReviewWorkspaceTab.split`, alongside Change map/Files/Discussion/Validation) — **but not shown by default**, unlike those. It only appears in the tab bar after a reviewer clicks a small "Split this PR into smaller pieces" entry button in the Files toolbar (`_splitViewRequested`, `_activateSplitView()` in `review_page.dart` — a same-day fix; the first version showed the tab for every PR regardless of intent). Each group has a "Review this group" button that filters the Files tab down to just that group's files (`_activeSplitGroupFilePaths`) — this reuses the *same* underlying sections/review-state machinery as the full-PR view, just filtered; marking a section reviewed from inside a split group updates the same `review_states` row the full-PR view would.
- Not available in preview mode (`_pullRequestId == null`) — same reasoning as agent context: preview mode has no `pull_request_id` to key a cache off.

### `create-capture-token` (2026-09-04, deployed)
Generates a new personal capture token for the signed-in caller — see `capture_tokens` above for why this exists (replacing the service-role master key every capture previously had to use directly). Real "Verify JWT" stays on (default): a caller must present a genuine Supabase session, and this function additionally calls `/auth/v1/user` itself to resolve a real user id, the same pattern `github-app-workspace` already uses for its GitHub identity check.
- **Request**: authenticated `POST`, optional `{ label?: string }`.
- **Success (200)**: `{ token: string, id: string, createdAt: string }` — `token` is the raw value, returned exactly once; only its SHA-256 hash (`_shared/capture_auth.ts`) is ever stored. There is no "show it again" path, by design, same as a GitHub personal access token.
- **Unauthenticated (401)**: no valid session, or `/auth/v1/user` didn't resolve a real user.
- Inserts as the caller themselves (their own `Authorization`/`apikey` forwarded to `capture_tokens`' insert, not a service-role key) — the table's own RLS (`auth.uid() = user_id`) enforces the rest, so no elevated credential is needed just to create one's own token.
- Frontend UI: a "Capture tokens" section on the profile page (`app/lib/capture_tokens.dart`, wired into `app/lib/profile_page.dart`) — generate a token (raw value shown exactly once), see existing tokens with their created/last-used/revoked status, revoke one. Replaces having to call this function by hand from a browser console. Also tested directly against the deployed function (confirmed it correctly rejects a request carrying only the publishable key, since that has no real user behind it).

### `capture-context` (2026-09-04, deployed)
Writes captured AI agent context (`ai_contexts` and its two child tables) on behalf of one real SapphireAI user, authenticated by a personal capture token instead of the service-role key. This is the same write logic `capture/lib/supabase_writer.dart` already performs directly — moved server-side, behind a real per-user credential, so the CLI (and eventually an IDE extension) no longer needs the master key at all.
- **Deployed with Supabase's platform "Verify JWT" check turned off** (`--no-verify-jwt`) — a capture token is not a Supabase JWT, so the platform check would reject every real request before this code ever ran. Authentication is entirely this function's own job: hash the provided token, look it up in `capture_tokens`, reject if missing or revoked.
- **Request**: `POST` with `Authorization: Bearer <raw capture token>` and `{ owner, repo, number, sections: [...] }`, `sections` matching the shape `supabase_writer.dart` already writes (`filePath`, `startLine`, `agentName`, `modelName`, `capturedAtLabel`, `prompt`, `promptVersion`, `reasoningSummary`, `outcomeSummary`, `confidenceLabel`, `provenance`, `disagreementDetected?`, `disagreementSummary?`, `activities: [...]`, `evidence: [...]`).
- **Success (200)**: `{ written: number, capturedByUserId: string }`.
- **Unauthenticated (401)**: no token given, or the token doesn't match any non-revoked row.
- Uses its own service-role key internally for the token lookup (no RLS policy lets an unauthenticated caller read anyone's row) and for the actual `ai_contexts` writes (that table's RLS already allows any *signed-in* user to write — this function's token check is what stands in for "signed in" here, since there's no real user JWT). The service-role key itself never leaves this function.
- **Live-verified end to end**: confirmed it rejects a bogus token (401), then — using a token manually inserted into `capture_tokens` to stand in for one `create-capture-token` would issue — confirmed a real write against PR #50 (`akhilsrivatsa/Sapphire-AI#50`), including replacing an existing captured row for the same file (the same delete-then-insert semantics `supabase_writer.dart` already uses). That test write briefly overwrote real captured data for one file in PR #50; restored by re-running the CLI capture afterward.
- Not yet called by anything except this manual test — the capture CLI itself hasn't been switched over from the service-role key to this function/personal tokens yet, and the IDE extension that would eventually call it doesn't exist yet either. Both are the next pieces of this work.

## Review intelligence contracts needed by the frontend

The frontend now exposes compact, clearly marked integration points for the
following data. These surfaces must remain labeled `Needs backend data` until
the corresponding response is live. Do not fill them with fixtures in
production.

### Recent branches

Repository and workspace queues need recently pushed branches that do not yet
have an open PR. The response should include:

```json
{
  "branches": [{
    "owner": "org",
    "repo": "service",
    "ref": "feature/ref",
    "headSha": "40-character SHA",
    "baseRef": "master",
    "pushedAt": "ISO-8601 timestamp",
    "actor": { "login": "user", "avatarUrl": "https://..." },
    "compareUrl": "https://github.com/.../compare/...",
    "pullRequestNumber": null
  }]
}
```

Exclude default branches and branches with an open PR. Apply the same GitHub
App installation boundary as the workspace repository list.

### Pull request conversations

The `Discussion` tab needs GitHub review comments, issue comments, replies, and
thread resolution state. Each thread needs a stable id, author, body, creation
and update timestamps, file path and line/side when applicable, reply list,
resolution state, resolver, and the GitHub URL. The read response must preserve
GitHub ordering. Future writes must use the signed-in user's token so GitHub
attributes comments and resolutions to the human reviewer.

### Authored test plans

The `Validation` tab needs a PR-scoped plan with ordered steps. Each step needs
a stable id, title, instructions, expected result, source (`author`, `agent`,
or `repository`), related files, status, and optional check or annotation ids.
GitHub check annotations should include path, line range, severity, message,
and details URL. Generated plans must be labeled as generated and must never be
presented as executed results.

### Agent session feed

The workspace rail needs an aggregate feed keyed by installation and reviewer.
Each item needs session id, repository, PR number when present, agent/model,
status, started/finished timestamps, concise outcome, changed-file count, and
the captured-context record ids already stored by Phase 11. Access must follow
the same repository authorization boundary as every other workspace feed.

## Public REST calls the frontend makes directly (no Edge Function involved)

For public repos, straight from the browser, unauthenticated:
- `GET /repos/{owner}/{repo}/pulls/{number}/files` — changed files + diffs
- `GET /repos/{owner}/{repo}/pulls` — every open PR, with author + requested reviewers (backs the dashboard)
- Each changed file's `raw_url` (from the files response above) — full content, used by agent-context manifest validation. Private repos get equivalent content inline from `github-app-pr-files`'s `rawContent`, not a URL.

## Removed

- **Tree-sitter code classification (2026-08-31)**: `app/lib/tree_sitter/` (the WASM-based parser, structural classification, and within-diff call-reference detection from Phase 9, PR #8) and its `app/test/tree_sitter/` tests are deleted, along with the code-kind filter and "may relate to" links in `review_page.dart` that were built on it, the `web-tree-sitter` WASM bootstrap in `app/web/index.html`, and the associated `.kind-badge`/`.related-links` CSS. Reason: the project moved to an LLM-first (Gemini) approach for code understanding — see "Planned" below — and decided not to keep two parallel systems (deterministic + LLM) running for the same job during the MVP. `Section.codeKind` and `Section.relatedSectionIds` no longer exist on the model; the demo data in `demo_review.dart` was updated to match. `docs/changes/0008-tree-sitter-code-classification.md` and `docs/changes/0013-private-repo-content-and-code-kind-filter.md` remain as historical record of what was built and why, even though the feature itself is gone.
- **Eager `classify-pr` and everything built on it (2026-09-01)**: `app/lib/code_classification.dart`, `code_classification_contract.dart`, `diagram_view.dart`, `mermaid_interop.dart` and their tests deleted; `Section.codeKind`/`relatedSectionIds` removed from the model again; the code-kind filter, badges, "may relate to" chips, the "Diagram" button, and the Mermaid CDN bootstrap in `index.html` all removed from `review_page.dart`. The `classify-pr` Edge Function itself is left deployed but uncalled — not deleted, since removing a live Supabase function is a separate, deliberate action, but nothing in the frontend invokes it anymore. Reason: this was the Gemini-first replacement for tree-sitter's eager classification, but repeated live testing (`docs/changes/0022`, `0026`, `0029`) kept finding real reliability failures on Groq for real, sizeable PRs — a token-budget overflow, a lockfile blowing the budget on its own, and finally a genuine model-capability ceiling (`json_validate_failed` on complex, many-item nested schemas) that no amount of budget tuning fixed. Rather than keep chasing that, structural understanding moved to the same on-demand, selection-scoped model as `explain-block` — see `docs/changes/0032-selection-based-explain.md`. A small, targeted request is a much easier target for either provider than "classify an entire PR in one call," which incidentally makes reliability mostly a non-issue too.
- **`explain-block`'s hypothetical "state trace" (2026-09-01)**: the `variableName`-triggered follow-up that asked the model to invent 2-3 example scenarios for how a variable changes, and the "Track state changes" toolbar button that triggered it, are both gone — `StateTrace`/`StateTraceExample` removed from `explain_block_contract.dart`, `variableName` removed from `explain-block`'s request. Replaced by `find-usage` (see above): grounded in the PR's real usages instead of invented scenarios, and reachable from the same toolbar under "Show usage". See `docs/changes/0033-show-usage.md`.

## Phase 11 (AI context capture) — current state

All three sub-phases are done: frontend contract + UI (11A, PR #10, `docs/changes/0010-agent-context-ui.md`), a capture tool (11B, `capture/`, `docs/changes/0011-agent-context-capture-cli.md`), and real storage (11C, `docs/changes/0012-agent-context-supabase-storage.md`). `capture/` writes to `ai_contexts`/`ai_context_activities`/`ai_context_evidence` using the Supabase service role key; `app/lib/review_page.dart` reads from there for any real PR with persistence on, via `app/lib/agent_context_supabase.dart`.

The original git-committed `.diffstate/agent-context.json` sidecar — which had **no access control at all**, a real problem once a real captured prompt (not a fixture) got pushed as part of testing 11B — is now only a fallback, used solely by preview mode (`?preview=1`, which skips persistence by design and so has no `pull_request_id` to key a Supabase read off).

Still open:
- `capture/` only supports Claude Code right now. The parser/builder split in that package exists so a second agent could be added without a rework, but nothing else is wired up.
- "Code the human never actually looked at" isn't in the schema yet — a cross-team schema question, not just a backend gap.
- The capture tool's write path isn't atomic (delete-then-insert across two HTTP calls) — fine for one person running it locally, not safe for concurrent runs (e.g. from CI) without more work.
- Real access control was verified structurally (RLS is on, policies match the `sections` pattern) but not yet exercised end-to-end as an actual signed-in reviewer in a browser — worth doing before trusting it fully.

## Planned — next backend phases (not started, this is the roadmap)

**Goal**: cut the time it takes to review a PR from around 30 minutes to around 10. Everything below is in service of that number.

**LLM provider decision (2026-08-31)**: Google Gemini, not Anthropic/Claude. Anthropic has no ongoing free tier; Gemini does. `explain-pr` was originally built against the Anthropic SDK and needs rewriting against `@google/genai` (Deno, `npm:@google/genai` specifier) before any of this can actually run. Needs a `GEMINI_API_KEY` Supabase secret — not yet provided.

**LLM-first philosophy for the MVP (2026-08-31)**: use the LLM for structural classification too (variables/functions/branches/loops, call graph, line numbers), not just narrative/judgment — reversing the earlier hybrid plan below. Reasoning: the existing tree-sitter classifier only covers 5 languages (Dart, JS/JSX, TS/TSX, Python — see `language_registry.dart`), so it has 0% coverage on everything else a real GitHub PR could be written in; an LLM has 100% language coverage with an accepted ~90% accuracy, which given PRs are small is a fine trade for now. The trick that makes line numbers reliable from an LLM: feed it source with line numbers already attached (same reason `Read`-style tools and Cursor return correct line numbers — the number is given, not computed), never ask it to count from scratch. **Update (2026-08-31): tree-sitter has since been removed entirely** (see "Removed" below) rather than left running alongside the new approach, and its replacement — the `classify-pr` function — is written (see the Edge Functions section above), restoring the code-kind filter and "may relate to" links on the same trade-off. Not deployed yet (needs `GEMINI_API_KEY` and Supabase deploy access this session doesn't have). Can revisit a deterministic approach later once real usage shows where the ~10% LLM error rate actually hurts. Exception: **write-actions get a tighter bar** — Phase C's AI-auto-fix-and-merge should have a human confirmation step even under this looser accuracy philosophy, since a bad auto-merge costs more than a mislabeled variable in a read-only view.

**No unsolicited output, fully (2026-09-01)**: every LLM-backed feature is now triggered on demand by selecting text in a diff — nothing runs automatically when a PR opens. This is a real reversal from the original plan below, which made structural classification the one eager exception (running PR-wide on every load). That eager call (`classify-pr`) turned out unreliable in practice on real PRs — see "Removed" below for the full story — and was retired in favor of scoping every request down to exactly what the reviewer selects, which incidentally also mostly sidesteps the reliability problem: a tiny, targeted request is a much easier target for both providers than "classify every symbol across an entire PR in one call."

### Phase A — really understanding the code (highest priority)

- ✅ **Explain a selection, on demand**: rebuilt 2026-09-01 around real text selection. Select any text inside a diff (not just a pre-defined chunk) and a floating toolbar appears with "Explain", calling `explain-block` scoped to exactly the selected line range. The original per-section "Explain" button still exists too; both share the same underlying fetch/cache/render machinery, keyed by either a real section id or a synthetic `file:start:end` key for a selection. See `docs/changes/0032-selection-based-explain.md`.
- ✅ **Show how a variable is actually used**: built 2026-09-01, replacing the earlier "Track state changes" (which asked the model to invent hypothetical scenarios). If the selection looks like a single identifier, the toolbar also offers "Show usage" — a deterministic client-side search (`findUsages`) finds every real line across the whole PR where that name appears, then `find-usage` explains how the value flows across just those real lines. Clicking a result scrolls to and highlights the real line. Also reachable from inside an open "Explain" panel by clicking one of its `notableVariables` chips. See `docs/changes/0033-show-usage.md`.
- ✅ **Flagging complicated/risky code paths**: built 2026-08-31, folded into `explain-block`'s response (a `risk: {level, reason}` field) — same on-demand trigger as above, no separate call. See `docs/changes/0027-explain-block-risk-assessment.md`.
- **Agent prompts/reasoning per diff section**: already done — this is Phase 11 (`ai_contexts` / `ai_context_activities` / `ai_context_evidence`, see above). Nothing new needed here beyond UI polish.
- **Not rebuilt yet on the new on-demand model**: structural classification (the code-kind filter, badges) and the relationship diagram — retired 2026-09-01 along with eager `classify-pr` (see "Removed" below). "May relate to" links are effectively superseded by "Show usage" above for the identifier case, though a broader "related code" notion (not just same-name usages) still isn't rebuilt. If these come back, they'd need to be scoped down to a selection the same way explain/usage now are, not rebuilt as a PR-wide eager call.
- ✅ **A "live debugger" in the review window — the simulated interpretation.** Built 2026-09-03 as "Dry run": select a block, optionally type sample input values (or ask the model to invent some), and step through a model-narrated simulation of that block one line at a time, with the current line highlighted in the diff. Explicitly labeled as a simulation, not real execution. The *real* code-execution interpretation (real breakpoints, a sandboxed runtime per language, a real security boundary for untrusted PR code) remains a separate, much larger, unstarted project — this only closes the simulated half. See `docs/changes/0034-dry-run.md`.

### Phase B — comments and private notes

- Reviewer comments synced back to the real GitHub PR — needs a new Edge Function (no comment-writing capability exists yet; the GitHub App's `Pull requests: Read & write` permission already covers it).
- Private per-reviewer notes on a block, not pushed to GitHub, so a reviewer can pick a PR back up later — **needs a decision**: fully ephemeral (gone when the tab closes, no backend at all) or persisted-but-private-to-that-reviewer (a new Supabase table, RLS matching `review_states`, so it survives closing the tab). Not yet decided.

### Phase C — nits shouldn't block a merge

- Gemini classifies a comment/diff hunk as a nit vs. something substantive (structured output again).
- For nits: either the AI fixes it directly, or the reviewer fixes-and-merges without the PR sitting in the queue waiting on a resolved-comment cycle. Auto-merge specifically should keep a human confirmation step (see the accuracy-philosophy note above).
- Human-confirmed merge is now available through `github-pr-control`. Any
  future AI-proposed fix must still stop at the same confirmation boundary.

### Phase D — auto-split a big PR into an ordered story

- ✅ **Built 2026-09-03** (out of sequence, at the user's direction, ahead of Phases B/C) as "Split this PR": a new Split tab proposes grouping the PR's files into smaller logical pieces, each independently reviewable through the existing Files view filtered down to that group. See `split-pr` above and `docs/changes/0035-split-pr.md`.
- What actually shipped differs from the original plan below in one way: grouping isn't deterministic graph-work built on Phase A's (since-retired) call-graph data. It's a single LLM call over lightweight per-file stats (change size + hunk-header context, never full file content) — chosen specifically to avoid depending on classify-pr's call-graph output, which no longer exists. Still correctly avoids the token-budget failure mode that retired `classify-pr`, just via a different mechanism (bounding the prompt by file *count*, not file *size*, rather than by working from pre-computed structural data).
- Not done: presenting groups "one at a time, head to tail" as a guided sequence — today a reviewer picks any group via "Review this group"; there's no forced or suggested linear walkthrough, no progress tracking across groups, and no per-group "mark this group done, move to the next."

## Not done yet

- **Multi-tenant capture — mostly done.** Backend (2026-09-04): `capture_tokens` + `create-capture-token`/`capture-context` replace the service-role key with a real per-user credential. CLI (`capture/`, same day): `CAPTURE_TOKEN` now calls `capture-context` directly, checked before the service-role key. Profile page: a real "Capture tokens" UI (generate/list/revoke), replacing a browser-console workaround. VS Code extension (2026-09-04, `vscode-extension/`, see `docs/changes/0037-vscode-capture-extension.md`): captures from inside the editor via the same personal-token pipeline — deliberately on-demand only (one explicit command, no background watching), never a silent listener the moment it's installed. **Not packaged or published** — there's no `.vsix`/Marketplace listing yet, and it hasn't been driven inside a real VS Code window this session (its ported parsing/building logic has real unit test coverage; the VS Code integration itself has not been run interactively). JetBrains support and real distribution are the remaining pieces.
