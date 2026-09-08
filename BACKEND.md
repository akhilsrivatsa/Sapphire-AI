# Backend — what exists, and the contract the frontend relies on

Snapshot of the backend side, kept up to date as it changes. Pairs with `frontend.md` (owned by the frontend side — see its "Repository module boundaries" section in `DESIGN.md` for how the two are meant to stay independently deployable). This doc is narrower than `DESIGN.md`/`PROGRESS.md`: what's actually built, and the exact shapes the frontend can depend on.

For the full "how we got here" story behind any decision below — including several real bugs found only by testing against real PRs — see the dated write-up in `docs/changes/`. This doc states current behavior; it doesn't re-tell those stories.

## Where things live

- **Supabase project**: `vtndflbwyjhpxdmuxzlb` (dashboard: https://supabase.com/dashboard/project/vtndflbwyjhpxdmuxzlb). Postgres + auto-generated REST API + Auth + Edge Functions — no custom server run anywhere.
- **Project URL + anon key**: hardcoded in `app/lib/supabase_client.dart` — deliberate, not a leak. The anon/"publishable" key is meant to be embedded in client-side code; real access control happens through row-level security (below), not by keeping this key secret.
- **Edge Functions**: `supabase/functions/` in this repo. Deployed via the Supabase CLI (`supabase functions deploy <name> --project-ref vtndflbwyjhpxdmuxzlb`), not automatically on push. The function must be redeployed whenever its source changes.
- **GitHub App private key**: stored as a Supabase secret (`GITHUB_APP_PRIVATE_KEY`), never in this repo, never in the frontend. Only the Edge Functions can read it.

## Database schema

Managed by the files in `supabase/migrations/`:

- **`pull_requests`** — one row per PR SapphireAI has ever loaded. `owner`, `repo`, `number`, `title`, `url`. Unique on `(owner, repo, number)`.
- **`sections`** — one row per reviewable chunk of a diff. `pull_request_id` (FK), `file_path`, `stable_id` (hash of file path + normalized chunk text — an edited chunk gets a *new* stable_id, so it's treated as unreviewed rather than silently keeping a stale decision), `start_line`, `end_line`, `is_simple`. Unique on `(pull_request_id, stable_id)`.
- **`review_states`** — one row per (section, reviewer) decision. `section_id` (FK), `reviewer_id` (FK to `auth.users`), `status` (`lgtm` | `needs_changes` | `deferred`), `updated_at`. Unique on `(section_id, reviewer_id)`.
- **`ai_contexts`** / **`ai_context_activities`** / **`ai_context_evidence`** — real storage for captured agent context (Phase 11, below), replacing a git-committed `.diffstate/agent-context.json` sidecar that had no access control at all. Mirrors the shape `app/lib/agent_context.dart` defines. Matched to a diff section by `(pull_request_id, file_path, start_line)`, not `section_id`, since a capture can happen before anyone has opened that PR in SapphireAI.
- **`profiles`** — one owner-scoped row per Supabase Auth user: GitHub display metadata, `plan`, the 14-day trial window, and a selected repository owner/name (a UI preference only — authorization is always recomputed through GitHub).
- **`capture_tokens`** — personal tokens for the AI-context capture pipeline (`user_id` FK, `token_hash` — only the hash is ever stored, `label`, `created_at`, `last_used_at`, `revoked_at`). See `create-capture-token`/`capture-context` below. Narrower RLS than `ai_contexts`: a user's own tokens are private to them.
- **`pr_splits`** / **`pr_split_groups`** / **`pr_split_group_files`** — caches "split this PR" (see `split-pr` below). One `pr_splits` row per PR (`overall_summary` + unique `pull_request_id`), one `pr_split_groups` row per proposed group (`position`, `title`, `summary`), one `pr_split_group_files` row per file in a group. Normalized rather than one JSON column, same reasoning as `ai_context_activities`/`ai_context_evidence`. Recomputing deletes the old `pr_splits` row (cascading) and inserts fresh ones.
- **`pr_narratives`** / **`pr_narrative_features`** / **`pr_narrative_feature_sections`** / **`pr_narrative_references`** — caches "Walk me through this PR" (see `narrate-pr` below). One `pr_narratives` row per PR (`hook`, `overall_summary`, `entry_point_section_id`, unique `pull_request_id`), one `pr_narrative_features` row per beat, `pr_narrative_feature_sections` as the join table (a feature can span several sections, across files), `pr_narrative_references` as a flat edge list between features (not yet populated — see `narrate-pr`). Same delete-then-insert recompute shape as `pr_splits`.

**Row-level security**: `profiles` and `capture_tokens` are owner-only. `pull_requests`, `sections`, `ai_contexts`/`ai_context_activities`/`ai_context_evidence`, `pr_splits`/`pr_split_groups`/`pr_split_group_files`, and `pr_narratives`/`pr_narrative_features`/`pr_narrative_feature_sections`/`pr_narrative_references` are readable/writable by anyone signed in — they describe PR/diff/agent-context/split/narrative structure, a shared fact every reviewer should see the same version of, not anyone's private opinion. (The `pr_splits` and `pr_narratives` families also allow delete, unlike the append-only `ai_contexts` family, since recomputing needs to replace the old result.) `review_states` is where privacy actually matters: a reviewer can only ever read or write their *own* rows (`auth.uid() = reviewer_id`) — multi-reviewer visibility was deliberately decided against.

No table stores diff or file content — only metadata (hashes, line numbers, status). Actual code is always fetched live from GitHub, never persisted.

## Auth

- **Sign-in**: GitHub OAuth via Supabase Auth, requesting `read:org repo`. `read:org` supports workspace membership discovery; `repo` is used only for human-attributed PR review/update-branch/merge actions. Read-side private repository access still prefers the scoped GitHub App installation.
- **Session persistence**: `app/lib/auth.dart` initializes auth once before routing. The plain `package:supabase` client doesn't persist sessions on its own, so the app stores the session in `localStorage` under the key `diffstate.session` (not Supabase's default key). It also retains the GitHub provider token across Supabase access-token refreshes, since refreshed sessions may omit it and `github-app-workspace` still needs it.
- **OAuth callback**: every route, including `/`, exchanges the PKCE `code` before choosing the page and removes one-time auth parameters from the URL. Callback stays `https://vtndflbwyjhpxdmuxzlb.supabase.co/auth/v1/callback`; frontend return URLs must be in the Supabase redirect allowlist.
- **Redirect allowlist**: **whenever the deployed frontend's URL changes (e.g. moving hosts), add the new URL to Authentication → URL Configuration, or sign-in breaks.**
- **Username**: `supabase.auth.currentUser.userMetadata['user_name']` holds the GitHub login once signed in.

## GitHub integrations — two separate ones, don't confuse them

1. **OAuth App** (via Supabase Auth) — identifies the viewer, verifies org memberships, discovers repositories, submits write actions as that human with `read:org repo`.
2. **GitHub App** ("DiffState Reviews", https://github.com/apps/diffstate-reviews) — separate, installed per-repo, used for scoped repository reads (`Contents: Read`, `Pull requests: Read & write` — read only for private-repo PR data; new human write actions never use the App token). Install URL: `https://github.com/apps/diffstate-reviews/installations/new`. Needs `GITHUB_APP_ID`/`GITHUB_APP_PRIVATE_KEY` (set).

Authenticated workspaces merge both live GitHub sources: public repositories visible to the signed-in OAuth identity, plus private/public repositories granted to matching GitHub App installations (App-installed entries win dedup). Individual public PR routes can still use the browser fallback.

## Edge Functions — deployed today

All live behind Supabase's JWT check. Security-sensitive functions should also validate the caller against `/auth/v1/user`; a public `apikey` alone is not an authenticated SapphireAI user.

### `github-app-workspace`

Returns the signed-in viewer's authorized GitHub App workspace. Browser sends the GitHub OAuth provider token in `x-github-token`; the function verifies the viewer through `/user`, loads `/user/orgs` and public `/user/repos`, intersects verified account owners with the App's installations, and only then mints installation tokens.

- **Request**: authenticated `POST` with no body.
- **Success (200)**: `{ viewerLogin, grantedScopes, oauthScopeMetadataAvailable, installUrl, accounts, repositories, pullRequests, warnings }`; exact field contract in `frontend.md`. Empty scope metadata is valid for a GitHub App user token and must not trigger reconnect.
- **Reconnect required (401)**: missing/invalid GitHub provider token. **Upstream failure (502)**: GitHub or installation enumeration failed.
- Public collaborator/org repos are grouped by owner even with no matching installation (`accessKind: "shared"`, `installed: false`, non-zero `repositoryCount`) — frontend keeps them selectable. An owner with neither public repos nor an installation returns `installed: false`, `repositoryCount: 0` (frontend shows Connect).
- A personal installation is visible only to that GitHub login; an org installation only to a verified member. For an installation owned by another account/org where the viewer is an outside collaborator, the function checks the viewer's permission on every installed repository and returns only ones GitHub confirms readable access to.
- The GitHub numeric id from `/user` must match the authenticated Supabase user's GitHub identity (prevents provider-token substitution). Provider/installation tokens are never persisted, logged, or returned to the browser.

### `github-app-pr-files`
Fetches a PR's changed files through the GitHub App's installation token.
- **Request**: `POST { owner, repo, number }`
- **Success (200)**: `{ files: [{ path, diffText: string | null, rawContent: string | null }] }`
- **App not installed (404)**: `{ error: "not_installed", installUrl }`. **Other failure (500)**: `{ error: string }`.
- Dart caller: `GitHubAppAdapter.fetchPullRequestFiles`.
- `rawContent`: each non-removed file's full content at the PR's head sha, fetched concurrently by the function itself (the installation token can't safely reach the browser). Null on a per-file failure (binary, too large) rather than failing the whole request — this is what makes agent-context and other on-demand features work on private repos at all.

### `github-pr-control`

Live GitHub control plane for one PR.

- **Authentication**: valid SapphireAI bearer token + GitHub provider token in `x-github-token`; verifies `/user`'s numeric GitHub id matches the Supabase Auth user's GitHub identity.
- **Read token**: GitHub App installation token when installed, otherwise the viewer token for a public repo. **Write token**: always the verified viewer OAuth token, so GitHub attributes approvals/change-requests/branch-updates/merges to the human, not the App.
- **Status**: `POST { action: "status", owner, repo, number }`. **Mutations**: `review` (`APPROVE`/`REQUEST_CHANGES`), `update_branch`, `merge` — every mutation requires the current 40-character `expectedHeadSha`; merge also requires an allowed `mergeMethod`.
- **Snapshot**: PR identity, viewer capability, checks/statuses, branch protection requirements when visible, latest effective reviews, requested reviewers, merge blockers, allowed merge methods, open branch stack.
- **Stack policy**: same-repo PRs linked by `child.base.ref == parent.head.ref`; an open downstack PR blocks merging the current one.
- **Safety**: never persists/logs either GitHub token. Stale SHA → `409 head_changed`. Empty OAuth scope metadata is treated as unknown (GitHub App user tokens don't use OAuth scopes) rather than blocking — GitHub's own mutation response stays authoritative either way.

### `github-app-pull-requests`
Lists every open PR in one repo through the GitHub App's installation token — private-repo equivalent of `GitHubAdapter.fetchOpenPullRequests`; frontend's exact-repository fallback when the public GitHub API 404s.
- **Request**: `POST { owner, repo }`
- **Success (200)**: `{ pullRequests: [{ number, title, updatedAt: ISO-8601 UTC, authorLogin, requestedReviewerLogins: string[] }] }`, newest-updated first, paginated internally.
- **App not installed (404)** / **other failure (500)**: same shapes as above.
- Dart caller: `GitHubAppPullRequestFeed.fetchOpenPullRequests` (`app/lib/adapters/github_app_pull_request_feed.dart`).

### `_shared/github_app.ts`
Not callable directly — the App JWT / installation-token handshake shared by every function above. `getInstallationToken(owner, repo)` → a token, or `null` if the App isn't installed there. Any new function acting through the GitHub App should use this rather than reimplementing it.

### `_shared/llm.ts`
Not callable directly — provider-neutral structured-JSON generation, shared by every LLM-backed function. Provider is swappable via the `LLM_PROVIDER` secret (`"gemini"`, the default, or `"groq"`) rather than hardcoded: Gemini's free tier caps at 20 requests/day/project, too low to develop against alone; Groq is far more generous on request count. Callers pass one neutral shape (`systemInstruction`, `prompt`, `schemaName`, `schema` — this file's own small `JsonSchema` type) and get back parsed JSON regardless of provider; neither vendor's real SDK/API shape is allowed to leak past this file.
- **`maxPromptChars()`**: provider-aware budget, not one constant — **100,000 for Gemini** (generous context window; its real constraint is request *count*, not size) vs. **12,000 for Groq** (`openai/gpt-oss-20b` caps at 8,000 tokens/minute; this number was revised down twice after real overflows on denser real-world content — see `docs/changes/0026`/`0029` for that history). Callers apply this themselves to whatever they send.
- **`windowedNumberedContent()`**: numbers every line by its real file position, then — only if the budget is exceeded — windows around the caller's selection instead of truncating from the top (numbering happens *before* windowing so a kept line's number always matches its real position).
- **Known limitation**: Groq's free model is unreliable generating valid strict-mode JSON for a large, deeply-nested schema (`json_validate_failed`) — a genuine model-capability ceiling, not a budget problem. This is *why* eager whole-PR classification was retired (see "Removed"); flatter schemas (`explain-block` and everything after it) are reliable on Groq even on large files.
- Unit tested (`_shared/llm_test.ts`).

### `classify-pr` (2026-08-31, deployed, **not called by the frontend**)
Structural classification for a PR's changed files (definitions/references, in-PR call graph). Retired 2026-09-01 — see "Removed" for why. Left deployed rather than deleted (a separate, deliberate action), in case a future on-demand version reuses the shape.
- **Request**: `POST { files: [{ path: string, content: string }] }`.
- **Success (200)**: `{ files: [{ path, definitions: [{ name, kind, startLine, endLine }], references: [{ name, line }] }] }`.
- **Not configured (501)** / other failures: same shape as `explain-block` below.

### `explain-block` (2026-08-31, deployed; state-trace mode removed 2026-09-01)
Explains one selected block of a diff, on demand — nothing runs until a reviewer clicks. Also returns a risk assessment (`risk: {level, reason}`, same call, no separate button).
- **Request**: `POST { filePath: string, content: string, startLine: number, endLine: number }` — full file content sent by the frontend, fetched lazily only for the clicked file.
- **Success (200)**: `{ explanation: string, notableVariables: string[], risk: { level: "low"|"medium"|"high", reason: string } }`. `notableVariables` names are meant to be handed to `find-usage`, not traced inline.
- **Not configured (501)** / **other failures**: same shape as above.
- Dart caller: `ExplainBlockClient` (`app/lib/explain_block.dart`); parsing in `app/lib/explain_block_contract.dart`, unit tested.
- Uses `windowedNumberedContent()` so the reviewer's selection is always kept in full regardless of file size.
- System instruction explicitly guards against risk-inflation — live-verified this doesn't over-suppress real signal (correctly distinguished a trivial function from a genuine race condition, naming the exact mechanism each time); one subtler case (a cache that clears entirely on overflow) came back "low" where a stricter reviewer might say "medium" — real model-calibration behavior, worth knowing, not a bug.
- Used to also handle a `variableName`-triggered hypothetical "state trace" — removed 2026-09-01, replaced by `find-usage` (grounded in real usages instead of invented scenarios). See `docs/changes/0033-show-usage.md`.

### `find-usage` (2026-09-01, deployed)
Explains how one variable/identifier is actually used across a PR's changed files, on demand — the grounded replacement for the old hypothetical state trace. Doesn't search anything itself: the frontend already found every real line the name appears on (`findUsages` in `app/lib/usage_search.dart` — a plain word-boundary text search, not an LLM call) and sends just those matched lines here.
- **Request**: `POST { variableName: string, usages: [{ filePath: string, line: number, snippet: string }] }` — at most 30 (frontend caps its own search at 20; this is a defensive re-check).
- **Success (200)**: `{ usages: [{ filePath, line, note }], flowSummary: string }`. Each usage echoes its own `filePath`/`line` so the frontend matches notes back reliably rather than relying on array order.
- If the frontend's search finds zero usages, this function is never called at all — nothing to explain, and every LLM call spends real, scarce quota.
- Dart caller: `FindUsageClient` (`app/lib/find_usage.dart`); parsing in `find_usage_contract.dart`; search logic in `usage_search.dart` — all unit tested.
- Clicking a result scrolls to and highlights the real line (`_highlightDiffLine`, `.diff-line-highlighted`) — guaranteed to work since `findUsages` only searches lines the diff actually renders.

### `dry-run-trace` (2026-09-03, deployed)
Simulates one selected block running against sample input values, on demand — explicitly **not real code execution** (no sandboxed runtime exists here; that's a separate, much larger project). The model narrates what each line does and what tracked variables become; the frontend labels every result as a simulation.
- **Request**: `POST { filePath, content, startLine, endLine, inputsText?: string }`. `inputsText` is deliberately freeform (e.g. `"amount = '12.50', count = 3"`), not a structured map — the model interprets however it's phrased. Omitted/empty means "invent your own plausible inputs."
- **Success (200)**: `{ inputs: [{ name, value }], steps: [{ line, note, variables: [{ name, value }] }] }` — the whole sequence at once (at most 12 steps); the frontend's Next/Prev buttons walk this client-side and never re-call the function.
- Dart caller: `DryRunClient` (`app/lib/dry_run.dart`); parsing in `dry_run_contract.dart`, unit tested.
- Clicking "Dry run" only opens the input form — the request fires on "Run" or "Generate sample data," the one on-demand action that genuinely needs reviewer input first.

### `split-pr` (2026-09-03, deployed)
Proposes splitting a PR's changed files into smaller, independently reviewable logical groups — purely internal to SapphireAI; **nothing is ever pushed back to GitHub as real pull requests**. Unlike every other on-demand action here, this needs the whole PR's shape to group sensibly, so — learning from `classify-pr`'s retirement (see "Removed") — it never sends full file content, only per-file stats (added/removed lines, hunk-header context) via `summarizeDiff()` in `app/lib/diff.dart`, keeping the prompt sized by file *count*, not file *size*.
- **Request**: `POST { files: [{ path, additions, deletions, hunkContexts?: string[], aiHint?: string }], overallGoalHints?: string[] }`. Capped at 200 files server-side. `aiHint`/`overallGoalHints` are optional real captured agent context (Phase 11) — built client-side from data already loaded, empty for the common case of a PR with none.
- **Success (200)**: `{ overallSummary: string, groups: [{ title, summary, filePaths: string[] }] }` — at most 8 groups, ordered as the recommended review sequence. The model picks its own shape: non-overlapping clusters for unrelated concerns, or overlapping depth passes (its own layer names) for one feature built end-to-end, where a file can land in more than one group. Every input file should appear in at least one group; `fillMissingFiles()` deterministically re-checks this and appends a fallback "Other changes" group for anything missed — found live, the model doesn't reliably comply on its own.
- Dart caller: `SplitPrClient` (`app/lib/pr_split_client.dart`); parsing in `pr_split_contract.dart`; `summarizeDiff()` in `diff_test.dart` — all unit tested.
- **Cached, not on-demand-only**: a reviewer explicitly clicks "Split this PR" and the result is saved to `pr_splits`/`pr_split_groups`/`pr_split_group_files`, so reopening the PR shows the same split without paying for a fresh call. "Recompute" replaces it.
- Frontend: a "Split" tab that **isn't shown by default** — only appears after clicking a "Split this PR into smaller pieces" entry button in the Files toolbar (`_splitViewRequested`/`_activateSplitView()`). "Review this group" filters the Files tab to that group's files, reusing the same sections/review-state machinery as the full-PR view (no separate review-state model for a "sub-PR"). Not available in preview mode (no `pull_request_id` to key a cache off).

### `narrate-pr` (2026-09-07, deployed, with a real UI — `docs/changes/0041`/`0042`)
Turns a PR into a guided narrative for "Walk me through this PR" (Milestone A of a larger redesign, `docs/changes/0041`): a hook, a short overall summary, and an ordered sequence of feature/concern-scoped beats (before/after/why/risk). Groups by **section** (one hunk — the same unit `splitDiffIntoChunks` already produces), not by file like `split-pr` — one file can serve two different features in the same PR, and file-level grouping would wrongly lump those together. Same never-send-full-content discipline as `split-pr`, applied per section instead of per file.
- **Request**: `POST { sections: [{ sectionId, filePath, additions, deletions, hunkContext?, isSimple?, aiHint? }], agentContext?: [{ filePath, prompt, reasoning }] }`. Capped at 300 sections server-side. `agentContext` is optional real captured agent context (Phase 11), used to ground the hook in the real ask rather than a diff-inferred guess — empty for the common case of a PR with none.
- **Success (200)**: `{ hook, overallSummary, entryPointSectionId, features: [{ id, title, before, after, why, sectionIds, risk }] }`. Every field's `maxLength` is deliberately tight (a "recap," not documentation). `fillMissingSections()` mirrors `split-pr`'s exact `fillMissingFiles()` fix for the same failure mode.
- **Cross-feature references were cut from this call after a real live-test finding**: nesting a `references` list under each feature reliably triggered Groq's `json_validate_failed` on complex schemas (the same ceiling documented below for `classify-pr`), and even after flattening it to a top-level edge list, the model separately undercounted badly (7 real sections collapsed to 1 feature) and once omitted a required key outright. Verified live against real PR #48 (2 sections → 1 feature) and #50 (7 sections → 4 features), both with full coverage after the cut. References move to their own call when the DAG milestone needs them — the Dart side (`confirmNarrateReferences()` in `app/lib/narrate_pr_contract.dart`, reusing `find-usage`'s deterministic search) is already built and waiting for it.
- Dart caller: `NarratePrClient` (`app/lib/narrate_pr_client.dart`); parsing in `narrate_pr_contract.dart`; caching in `narrate_pr_persistence.dart` (`pr_narratives`/`pr_narrative_features`/`pr_narrative_feature_sections`/`pr_narrative_references`, same delete-then-insert shape as `pr_splits`) — all unit tested where not Supabase-coupled.
- **Frontend**: a "Walkthrough" tab (`ReviewWorkspaceTab.narrate`), entry point styled as the primary action above the file list (deliberately more prominent than Split's), one feature at a time with Prev/Next (same interaction pattern as Dry Run's steps). Diffs render read-only inside a beat (`_renderDiffLines`'s new `interactive` parameter) so the same line never gets two live comment/selection anchors in the DOM at once — the Files tab stays the one place those actually attach. No DAG, no auto-chaptering yet (later milestones); full design in `/Users/akhil/.claude/plans/ai-native-code-review-workspace-hidden-shamir.md`.

### `create-capture-token` (2026-09-04, deployed)
Generates a personal capture token for the signed-in caller — replaces handing the capture pipeline the service-role master key directly. Real "Verify JWT" stays on; also calls `/auth/v1/user` itself to resolve a real user id, same pattern as `github-app-workspace`.
- **Request**: authenticated `POST`, optional `{ label?: string }`.
- **Success (200)**: `{ token: string, id: string, createdAt: string }` — `token` is the raw value, shown exactly once; only its SHA-256 hash (`_shared/capture_auth.ts`) is ever stored, no "show it again" path, same as a GitHub personal access token.
- **Unauthenticated (401)**: no valid session, or `/auth/v1/user` didn't resolve a real user.
- Inserts as the caller themselves (their own auth forwarded, not a service-role key) — `capture_tokens`' own RLS enforces the rest.
- Frontend UI: profile page's "Capture tokens" section (`app/lib/capture_tokens.dart`) — generate/list/revoke.

### `capture-context` (2026-09-04, deployed)
Writes captured AI agent context on behalf of one real user, authenticated by a personal capture token rather than the service-role key — the same write logic `capture/lib/supabase_writer.dart` performs directly, moved server-side behind a real per-user credential.
- **Deployed with Supabase's "Verify JWT" turned off** (`--no-verify-jwt`) — a capture token isn't a Supabase JWT, so the platform check would reject every real request before this code ran. Authentication is entirely this function's own job.
- **Request**: `POST` with `Authorization: Bearer <raw capture token>` and `{ owner, repo, number, sections: [...] }` (`sections` shape matches `supabase_writer.dart`: `filePath`, `startLine`, `agentName`, `modelName`, `capturedAtLabel`, `prompt`, `promptVersion`, `reasoningSummary`, `outcomeSummary`, `confidenceLabel`, `provenance`, `disagreementDetected?`, `disagreementSummary?`, `activities`, `evidence`).
- **Success (200)**: `{ written: number, capturedByUserId: string }`. **Unauthenticated (401)**: no token, or it doesn't match a non-revoked row.
- Uses its own service-role key internally (token lookup + the actual writes) — never exposed to the client.
- Live-verified directly against the deployed function, including a real write to a real PR — see `docs/changes/0036-capture-tokens.md` for the test details (and a real mistake made and fixed during that testing).
- Callers today: the capture CLI (`CAPTURE_TOKEN` env var) and the VS Code extension (`vscode-extension/`) — both call this instead of ever holding the service-role key.

## Review intelligence contracts needed by the frontend

The frontend exposes compact, clearly marked integration points for the following. These surfaces must remain labeled `Needs backend data` until the corresponding response is live — do not fill them with fixtures in production.

### Recent branches

Repository/workspace queues need recently pushed branches with no open PR yet:

```json
{
  "branches": [{
    "owner": "org", "repo": "service", "ref": "feature/ref",
    "headSha": "40-character SHA", "baseRef": "master",
    "pushedAt": "ISO-8601 timestamp",
    "actor": { "login": "user", "avatarUrl": "https://..." },
    "compareUrl": "https://github.com/.../compare/...",
    "pullRequestNumber": null
  }]
}
```

Exclude default branches and branches with an open PR. Same GitHub App installation boundary as the workspace repository list.

### Pull request conversations — done (2026-09-06)

`github-pr-comments` (`docs/changes/0039`) reads and writes real GitHub review comments, issue comments, and replies, grouped into threads: stable id, author, body, timestamps, file path/line/side when applicable, reply list, resolution state, resolver, GitHub URL. Resolution state is the one piece GitHub only exposes via GraphQL (`reviewThreads.isResolved`/`resolvedBy`, `resolveReviewThread`/`unresolveReviewThread`) — everything else is REST, matching every other GitHub integration in this codebase. Every write uses the signed-in user's own token, same convention as `github-pr-control`. Inline threads render next to their diff line in `review_page.dart`; general comments render in the Discussion tab.

### Authored test plans

The `Validation` tab needs a PR-scoped plan with ordered steps: stable id, title, instructions, expected result, source (`author`/`agent`/`repository`), related files, status, optional check/annotation ids. GitHub check annotations need path, line range, severity, message, details URL. Generated plans must be labeled as generated, never presented as executed results.

### Agent session feed

The workspace rail needs an aggregate feed keyed by installation and reviewer: session id, repository, PR number when present, agent/model, status, timestamps, concise outcome, changed-file count, and the captured-context record ids already stored by Phase 11. Same repository authorization boundary as every other workspace feed.

## Public REST calls the frontend makes directly (no Edge Function involved)

For public repos, straight from the browser, unauthenticated:
- `GET /repos/{owner}/{repo}/pulls/{number}/files` — changed files + diffs
- `GET /repos/{owner}/{repo}/pulls` — every open PR, with author + requested reviewers
- Each changed file's `raw_url` — full content, used by agent-context manifest validation. Private repos get equivalent content inline from `github-app-pr-files`'s `rawContent` instead.

## Removed

- **Tree-sitter code classification (2026-08-31)**: the WASM-based parser, structural classification, and within-diff call-reference detection (Phase 9), plus the code-kind filter and "may relate to" links built on it. Replaced by an LLM-first approach rather than running two parallel systems for the same job. `docs/changes/0008`/`0013` are the historical record.
- **Eager `classify-pr` and everything built on it (2026-09-01)**: the code-kind filter, badges, "may relate to" chips, the "Diagram" button. `classify-pr` itself is left deployed but uncalled. **Why**: repeated live testing against real PRs found real reliability failures on Groq — a token-budget overflow, a lockfile blowing the budget on its own, and finally a genuine model-capability ceiling (`json_validate_failed` on complex, many-item nested schemas) that no amount of budget tuning fixed (`docs/changes/0022`/`0026`/`0029`). Rather than keep chasing that, structural understanding moved to the same on-demand, selection-scoped model as `explain-block` (`docs/changes/0032`) — a small, targeted request is a much easier target for either provider than classifying an entire PR in one call, which incidentally makes reliability mostly a non-issue too.
- **`explain-block`'s hypothetical "state trace" (2026-09-01)**: asked the model to invent scenarios for how a variable changes rather than looking at real code. Replaced by `find-usage`, grounded in real usages. `docs/changes/0033`.

## Phase 11 (AI context capture) — current state

Done: frontend contract + UI (`docs/changes/0010`), the capture CLI (`capture/`, `docs/changes/0011`), real Supabase storage (`docs/changes/0012`), personal-token auth replacing the service-role key (`docs/changes/0036`), and a VS Code extension as a second capture surface (`docs/changes/0037`). `app/lib/review_page.dart` reads captured context via `app/lib/agent_context_supabase.dart` for any real PR with persistence on.

The original git-committed `.diffstate/agent-context.json` sidecar (no access control at all) is now only a fallback, used solely by preview mode (`?preview=1`, which has no `pull_request_id` to key a Supabase read off).

Still open:
- `capture/` and the VS Code extension both only support Claude Code right now. The parser/builder split exists so a second agent could be added without a rework, but nothing else is wired up.
- "Code the human never actually looked at" isn't in the schema yet — a cross-team schema question, not just a backend gap.
- The write path isn't atomic (delete-then-insert across separate HTTP calls) — fine for individual use, not safe for concurrent runs without more work.
- Real access control was verified structurally (RLS on, policies match `sections`) but not yet exercised end-to-end as an actual signed-in reviewer in a browser.

## Planned — next backend phases (the roadmap)

**Goal**: cut the time it takes to review a PR from ~30 minutes to ~10.

**Provider**: Gemini by default (`LLM_PROVIDER` secret), Groq as a free-tier-friendly alternative — see `_shared/llm.ts` above. **Everything is on-demand**: no LLM-backed feature runs automatically when a PR opens; every one is triggered by an explicit reviewer action. This was a real reversal from the original plan, which made eager PR-wide classification the one exception — see "Removed" for why that didn't work out.

### Phase A — really understanding the code (highest priority) — ✅ done

- ✅ **Explain a selection, on demand** (`docs/changes/0032`) — floating toolbar on any text selection, not just a pre-defined chunk.
- ✅ **Show how a variable is actually used** (`docs/changes/0033`) — grounded in real occurrences, not invented scenarios.
- ✅ **Flagging complicated/risky code paths** (`docs/changes/0027`) — folded into `explain-block`, no separate call.
- ✅ **Agent prompts/reasoning per diff section** — Phase 11, above.
- ✅ **A "live debugger," simulated interpretation** (`docs/changes/0034`) — "Dry run": step through a model-narrated simulation with sample/generated inputs, explicitly labeled as not real execution. The *real* code-execution interpretation (real breakpoints, a sandboxed runtime, a real security boundary for untrusted PR code) remains unstarted and much larger in scope.
- **Not rebuilt on the on-demand model**: structural classification (code-kind filter/badges) and the relationship diagram. "May relate to" is effectively superseded by "Show usage" for the identifier case; a broader "related code" notion isn't rebuilt. Would need to be scoped to a selection, not a PR-wide eager call, if it comes back.

### Phase B — comments and private notes — ✅ done

- ✅ **Reviewer comments synced back to the real GitHub PR (2026-09-06)** — `github-pr-comments`, `docs/changes/0039`. See "Pull request conversations" above.
- ✅ **Private per-reviewer notes on a block (2026-09-06)** — decided persisted-but-private (the user's own "save... from the last time" framing settled it): `reviewer_notes` table, RLS matching `review_states` exactly (`docs/changes/0040`).

### Phase C — nits shouldn't block a merge

- Classify a comment/diff hunk as a nit vs. substantive (structured output again).
- For nits: AI fixes directly, or reviewer fixes-and-merges without the resolved-comment cycle. Auto-merge keeps a human confirmation step regardless (a bad auto-merge costs more than a mislabeled variable). Human-confirmed merge already exists via `github-pr-control`; any future AI-proposed fix must stop at the same boundary.

### Phase D — auto-split a big PR into an ordered story — ✅ done, differently than planned

- ✅ **Built 2026-09-03** (ahead of B/C, at the user's direction) as "Split this PR" — see `split-pr` above, `docs/changes/0035`. Grouping isn't deterministic graph-work on classify-pr's (since-retired) call-graph data as originally planned — it's a single LLM call over lightweight per-file stats instead, avoiding the same token-budget failure mode a different way (bounding by file count, not file size).
- Not done: presenting groups as a guided, ordered walkthrough — today a reviewer picks any group freely, no forced sequence or cross-group progress tracking.

## Not done yet

- **Multi-tenant capture — done and live-verified.** Backend, CLI, profile-page UI, and a VS Code extension all exist (Phase 11, above). Real end-to-end test (2026-09-06): a real profile-page token, used by the extension via F5 against real PR #50, correctly captured all 7 files — verified in Supabase. The extension now also supports **auto-capture on push** (`docs/changes/0038`) — opt-in once (`sapphireai.autoCaptureOnPush`), then every fully-pushed commit on a branch with an open PR is captured with no further action; polls every few minutes rather than hooking a real git push event, since VS Code's Git API has no reliable one. Not yet driven through a real push cycle. The extension is packaged and installable today (a `.vsix` on [GitHub Releases](https://github.com/akhilsrivatsa/Sapphire-AI/releases), verified by actually running `code --install-extension` against it) but **not on the VS Code Marketplace** (needs a publisher account) and has **no LICENSE file** (the project has no declared license at all yet — a real decision, not a packaging gap). JetBrains support and Marketplace publishing are the remaining pieces.
