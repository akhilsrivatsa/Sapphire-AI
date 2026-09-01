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

### `classify-pr` (2026-08-31, deployed)
Structural classification for a PR's changed files — what kind of code each part is (`function` / `class` / `variable` / `branch` / `loop`) and a within-PR call graph, replacing the tree-sitter version removed the same day (see `docs/changes/0021-remove-tree-sitter.md`). LLM provider chosen by `_shared/llm.ts`, not decided here.
- **Request**: `POST { files: [{ path: string, content: string }] }` — the frontend sends full file content directly (same pattern as `explain-pr`), no GitHub-specific code in this function at all.
- **Success (200)**: `{ files: [{ path, definitions: [{ name, kind, startLine, endLine }], references: [{ name, line }] }] }`. Every line number is 1-indexed against the exact content sent in the request — the frontend numbers each line before sending it, specifically so the model's reported line numbers are trustworthy (it echoes a number that's already there rather than counting from scratch).
- **Not configured (501)**: `{ error: "not_configured" }` — no API key set for whichever provider `LLM_PROVIDER` selects.
- **Other failures**: `invalid_api_key` (502), `rate_limited` (429), `llm_api_error` (502), `parse_failed` (502, the model's response wasn't valid JSON).
- Dart caller: `analyzeChangedFiles` (`app/lib/code_classification.dart`), same function name and signature the old tree-sitter version used, so `review_page.dart`'s integration is effectively a drop-in swap. The actual definition/reference-matching logic (full-range containment, not midpoint; cross-file name matching) lives in `app/lib/code_classification_contract.dart`, kept free of any Supabase/browser import so it's unit-testable without a real network call (`app/test/code_classification_test.dart`).
- Spends `maxPromptChars()` across every changed file *combined*, not per file — a whole PR is batched into one request, so a per-file-only cap doesn't stop the total request from overflowing a provider's real limit. Once the budget runs out, remaining files are skipped entirely (not partially truncated) so whichever files are included stay complete. Truncates each included file from the start, not windowed — see the known Groq limitation above.
- Live-verified multiple times against real files from this repo (not fixtures), on both providers — see `docs/changes/0022-gemini-code-classification.md` and `docs/changes/0025-configurable-llm-provider.md`.

### `explain-block` (2026-08-31, deployed)
Explains one selected block of a diff, on demand — the primary "understand this code" interaction from the "Planned" section's Phase A, and the "no unsolicited output" rule in practice: nothing runs until a reviewer clicks. Also handles the variable-state-trace follow-up (concrete example scenarios, not an abstract description) and a risk assessment (Phase A's "flagging complicated/risky code paths" — folded into this same call rather than a separate button, since it's the same trigger and the same on-demand rule). Same `_shared/llm.ts` provider selection as `classify-pr`.
- **Request**: `POST { filePath: string, content: string, startLine: number, endLine: number, variableName?: string }` — full file content sent directly by the frontend, fetched lazily only for the file a reviewer actually clicked "Explain" on (never eagerly for every file, unlike `classify-pr`).
- **Success (200)**: `{ explanation: string, notableVariables: string[], risk: { level: "low"|"medium"|"high", reason: string }, stateTrace: { variableName, examples: [{ scenario, steps: string[] }] } | null }`. `stateTrace` is only present when `variableName` was in the request.
- **Not configured (501)** / **other failures**: same shape as `classify-pr` above.
- Dart caller: `ExplainBlockClient` (`app/lib/explain_block.dart`). Response parsing lives in `app/lib/explain_block_contract.dart`, same no-Supabase-import pattern, unit tested (`app/test/explain_block_contract_test.dart`, 13 tests).
- Uses `windowedNumberedContent()` (`_shared/llm.ts`) to build its prompt — the reviewer's selected lines are always kept in full, with as much surrounding context as the provider's budget allows, rather than truncating from the top of the file. Found live: with the old from-the-top truncation, a selection deep in a large file could fall entirely outside what the model ever saw.
- The system instruction explicitly guards against risk-inflation ("most code is low risk... don't inflate risk to seem thorough") — live-verified under Groq that this doesn't over-suppress real signal: correctly rated a trivial string-interpolation function "low" and a genuine time-of-check-to-time-of-use race condition "high", naming the exact mechanism in the reason. A subtler case (a cache that clears entirely on overflow instead of evicting) came back "low" where a stricter reviewer might call it "medium" — real model-calibration behavior, not a code bug, worth knowing about rather than assuming the label is always exactly right.
- Live-verified against real Gemini calls, and against real Groq calls including the exact large file that failed before the windowing fix.

## Public REST calls the frontend makes directly (no Edge Function involved)

For public repos, straight from the browser, unauthenticated:
- `GET /repos/{owner}/{repo}/pulls/{number}/files` — changed files + diffs
- `GET /repos/{owner}/{repo}/pulls` — every open PR, with author + requested reviewers (backs the dashboard)
- Each changed file's `raw_url` (from the files response above) — full content, used by agent-context manifest validation. Private repos get equivalent content inline from `github-app-pr-files`'s `rawContent`, not a URL.

## Removed

- **Tree-sitter code classification (2026-08-31)**: `app/lib/tree_sitter/` (the WASM-based parser, structural classification, and within-diff call-reference detection from Phase 9, PR #8) and its `app/test/tree_sitter/` tests are deleted, along with the code-kind filter and "may relate to" links in `review_page.dart` that were built on it, the `web-tree-sitter` WASM bootstrap in `app/web/index.html`, and the associated `.kind-badge`/`.related-links` CSS. Reason: the project moved to an LLM-first (Gemini) approach for code understanding — see "Planned" below — and decided not to keep two parallel systems (deterministic + LLM) running for the same job during the MVP. `Section.codeKind` and `Section.relatedSectionIds` no longer exist on the model; the demo data in `demo_review.dart` was updated to match. `docs/changes/0008-tree-sitter-code-classification.md` and `docs/changes/0013-private-repo-content-and-code-kind-filter.md` remain as historical record of what was built and why, even though the feature itself is gone.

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

**No unsolicited output (2026-08-31)**: explanations, state-change narration, risk flags, and diagrams are all triggered on demand — the user hovers or selects a specific block and asks for it. None of this runs automatically the moment a PR opens and dumps a narrative the reviewer didn't ask for. **Structural classification is the one exception** that has to run ahead of time, PR- or file-wide, because the code-kind filter needs every span's category before the user can filter by it — that part stays eager, everything else stays lazy and scoped to just the block asked about.

### Phase A — really understanding the code (highest priority)

- ✅ **Structural classification** (variables, functions, if/else, switch, loops) and **call graph / who-calls-whom / entry point**: built 2026-08-31 as `classify-pr` (PR #31) — the one eager call, runs per file/PR on load, fed line-numbered source, returning classified spans plus call edges across 5 kinds. Not deployed yet (needs `GEMINI_API_KEY` + Supabase deploy access). See `docs/changes/0022-gemini-code-classification.md`.
- ✅ **Explain just this block, on demand**, and **how a variable's state changes**: built together 2026-08-31 as `explain-block` — an "Explain" button per section, plain-English explanation of just that block, plus clickable variable chips that fetch 2-3 concrete example scenarios tracing that variable's actual value step by step (not an abstract narration). Not deployed yet (same blockers as `classify-pr`). See `docs/changes/0023-gemini-explain-block.md`. The old whole-PR flow (`explain-pr`, still Anthropic-based) remains a secondary/optional view, not migrated to Gemini yet.
- ✅ **Flagging complicated/risky code paths**: built 2026-08-31, folded into `explain-block`'s existing response (a `risk: {level, reason}` field) rather than a separate call — same on-demand trigger. See `docs/changes/0027-explain-block-risk-assessment.md`.
- ✅ **Diagrams for a highlighted section**: built 2026-09-01. Redesigned from the original plan (an LLM call per diagram) once it was clear `classify-pr` already computes real relationship data for "may relate to" — the diagram reuses that instead of asking a model to invent structure separately, which risked disagreeing with what "may relate to" already says. Deterministic, zero extra LLM calls, rendered client-side via Mermaid.js (lazy-loaded, on demand only, per `frontend.md`'s heavy-dependency rule). Undirected (a relationship graph, not a strict DAG) since the underlying data doesn't track call direction — same honest limitation "may relate to" already has. See `docs/changes/0028-relationship-diagram.md`. This completes Phase A.
- **Agent prompts/reasoning per diff section**: already done — this is Phase 11 (`ai_contexts` / `ai_context_activities` / `ai_context_evidence`, see above). Nothing new needed here beyond UI polish.
- **Flagged, not scoped yet (2026-08-31): a "live debugger" in the review window.** Two very different things this could mean, raised by the user but not yet decided between: (1) a *simulated* step-through where Gemini reports plausible variable values at each step, styled as a debugger UI, clearly labeled as a guess — buildable with the same pattern as everything else here; (2) *real* code execution with real breakpoints, which means a sandboxed runtime per language and a real security boundary for running untrusted third-party PR code — a separate, much larger infrastructure project, not a fit for the current Gemini-first work. Revisit once the rest of Phase A is done.

### Phase B — comments and private notes

- Reviewer comments synced back to the real GitHub PR — needs a new Edge Function (no comment-writing capability exists yet; the GitHub App's `Pull requests: Read & write` permission already covers it).
- Private per-reviewer notes on a block, not pushed to GitHub, so a reviewer can pick a PR back up later — **needs a decision**: fully ephemeral (gone when the tab closes, no backend at all) or persisted-but-private-to-that-reviewer (a new Supabase table, RLS matching `review_states`, so it survives closing the tab). Not yet decided.

### Phase C — nits shouldn't block a merge

- Gemini classifies a comment/diff hunk as a nit vs. something substantive (structured output again).
- For nits: either the AI fixes it directly, or the reviewer fixes-and-merges without the PR sitting in the queue waiting on a resolved-comment cycle. Auto-merge specifically should keep a human confirmation step (see the accuracy-philosophy note above).
- Human-confirmed merge is now available through `github-pr-control`. Any
  future AI-proposed fix must still stop at the same confirmation boundary.

### Phase D — auto-split a big PR into an ordered story

- Group related diff hunks/files internally (using the same call-graph data from Phase A to cluster what's actually connected) and present them to the reviewer one related group at a time, head to tail, instead of one big flat diff.
- Most exploratory of the four phases — the clustering logic itself can stay deterministic graph-work even though the graph's input data now comes from Gemini instead of tree-sitter; Gemini only needed for naming/summarizing each group. Correctly sequenced last.

## Not done yet

- **Multi-tenant capture**: `capture/` currently writes using the Supabase *service role key* (bypasses RLS entirely) and reads local session files from whoever's machine runs it — fine for one person, not something to hand out if other users are ever meant to run their own captures. Making this safe for multiple people needs real per-user auth in the capture tool (not a shared secret) before it's extended beyond one person's own sessions.
