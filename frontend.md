# SapphireAI frontend

SapphireAI is the product name. `diffstate` remains the Dart package and
local-storage namespace so existing persisted sessions continue to work. The
production alias is `sapphire-ai-review.vercel.app`.

This document is the working contract for the browser application in `app/`.
It records what the frontend owns, the product and engineering standards it
must preserve, and the data it expects from backend components. Update it when
a frontend/backend boundary changes.

## Current product surface

- The root route is a public product landing page when signed out and a live
  GitHub repository onboarding workspace when signed in.
- The landing CTA starts GitHub OAuth. A successful callback provisions the
  Supabase profile, loads only authorized GitHub App installations, and lets
  the reviewer choose the first repository queue to open.
- `?owner=OWNER&repo=REPO` selects one repository and remains the public-data
  fallback when that repository is not installed for the signed-in user.
- `?scope=owner&workspace_owner=OWNER` aggregates installed repositories for
  one verified GitHub user or organization. `?scope=all` aggregates every
  installation the signed-in user is authorized to enumerate.
- `?owner=OWNER&repo=REPO&pr=NUMBER` opens one real pull request for review.
- A real PR route loads its live GitHub checks, review decision, branch state,
  merge rules, and open stack in the merge center. The reviewer can approve,
  request changes, update a behind branch, or merge without leaving SapphireAI.
- `?demo=agent-context` is the only fixture route. Demo content must never be
  used as a fallback for the dashboard or a real PR route.
- `?preview=1` skips persistence for local review QA; it does not replace the
  requested PR with fixture data.
- Review state is stored per reviewer through Supabase on authenticated routes.
- Agent context is supplied by `.diffstate/agent-context.json` at the PR head.
- Trial status and the last selected repository are stored per user in
  `public.profiles`. Onboarding, dashboards, and real review routes enforce the
  same entitlement; demo and explicit local preview routes remain independent.

Repository and pull request options come from live GitHub App installations.
Accounts without an installation remain visible with a `Connect` action; no
hardcoded organization or repository list is permitted.

## Frontend ownership

The frontend owns:

- Routing, repository selection, loading states, filters, and review actions.
- Rendering and responsive behavior across desktop, tablet, and mobile.
- Public GitHub API adapters and clients for named backend contracts.
- Parsing and validating backend responses before they reach the UI.
- Reviewer identity presentation and local Supabase session restoration.
- Public acquisition, GitHub OAuth entry, repository onboarding, and trial
  presentation.
- The agent-context display model, including provenance, evidence, activity,
  reasoning summaries, and disagreement signals.
- Frontend unit tests, browser QA, accessibility, and the release web build.

The frontend does not own GitHub App secrets, installation-token creation,
database migrations, ingestion jobs, retention policies, or server-side access
control. Those belong under `supabase/` and ship in separate backend PRs.

## Production data rules

1. Dashboard data must come from GitHub or a documented backend endpoint.
2. Real review routes must render only the requested owner, repository, and PR.
3. Empty, unavailable, unauthorized, and not-installed are distinct states.
4. The UI must never silently substitute demo or stale fixture data.
5. Repository and reviewer identities must be displayed separately.
6. External data is untrusted: escape rendered text and validate response shape.
7. Adapter output stays platform-neutral; GitHub JSON fields do not leak into
   page rendering classes.

## UI and interaction standards

- Keep the interface operational, dense, and easy to scan. Avoid marketing
  layouts, decorative cards, and oversized typography inside work surfaces.
- Preserve the graphite navigation rail, neutral canvas, restrained borders,
  and established provenance colors.
- Treat the dashboard as a review workbench: use the persistent workspace rail,
  sticky command header, live queue metrics, and metadata-rich PR rows. Every
  metric and status must be derived from the pull request feed; never invent
  urgency, readiness, risk, or reviewer state for visual effect.
- Use compact controls with stable dimensions so loading, filters, badges, and
  review-state changes do not shift the layout.
- Use native controls with clear labels, keyboard focus, and meaningful empty
  or error states. Icon-only controls require an accessible name and tooltip.
- Operational sidebars must prioritize one summary, one scannable status group,
  and one action area. Do not repeat the same warning in the summary, blocker
  list, and action copy.
- PR actions must separate the review decision from the merge decision. Show
  repository-supported merge methods as a keyboard-accessible segmented
  control, keep unavailable merge actions visible with a concise blocker, and
  require confirmation against the current head SHA before submission.
- Review assignment and review outcome are separate live GitHub facts. Queue
  badges, filters, detail summaries, and available actions must all use the
  latest effective review per GitHub user. Never label an approved PR as
  awaiting review merely because GitHub cleared its reviewer assignment.
- Once the signed-in viewer has approved or requested changes, show that
  recorded decision instead of offering the same action again. Offer only the
  valid decision transition, and optimistically update the cached queue from
  the mutation response before revalidating the workspace.
- Stacked PR workflows are bottom-up. When a downstack PR remains open, replace
  the current merge command with a direct route to the lowest open layer. After
  a successful merge, offer the next upstack PR without automatically moving
  the reviewer away from the completed review.
- Empty checks, reviews, and stack states belong in compact status rows rather
  than full-height sections. Expand inline detail only when live items exist.
- Agent context opens as a fixed inspector over the workspace and must never
  resize the code review columns. Lead with the observable outcome, concise
  rationale, and evidence; keep the originating prompt and chronological
  activity in a collapsed disclosure. The inspector closes by button, backdrop,
  or Escape and becomes full-width only on small screens.
- Reserve red for an actual failed gate or destructive outcome. Recoverable
  connection and permission states use neutral or amber treatment and must say
  whether local review progress is preserved.
- Searchable selectors must update visibly on every keystroke, rank exact and
  close matches ahead of weaker matches, expose a live result count, and let
  Enter choose the best result. A `hidden` result must not remain visible due
  to component display styles.
- Do not nest cards. Use full-width bands for page structure and cards only for
  repeated PR or review items where a boundary is useful.
- At 390 px, page-level horizontal overflow is not allowed. Code and dense
  control groups may use their own local scrolling regions.
- Keep motion purposeful and brief, and disable nonessential animation when
  the user requests reduced motion.
- Show concise reasoning summaries and observable events. Never request, store,
  or display private hidden chain-of-thought.
- The public landing page must express SapphireAI's own product model: change
  map, context trace, evidence, and reviewer state. References may inform the
  funnel, but must not be mirrored in hero composition, copy, mockup framing,
  section order, visual identity, or interaction design.
- Do not fabricate customer logos, usage metrics, testimonials, risk scores, or
  review outcomes. Illustrative product previews must be clearly self-contained;
  authenticated queues and review routes always use live data.

## Navigation and performance standards

Performance is part of the product contract. The expected loading-state order
is: **fresh content**, **cached content while revalidating**, **layout-matched
skeleton**, then **scoped error state**. Do not jump directly to a blocking
loader when a less disruptive state is possible.

- Same-origin application links use the History API router in
  `app/lib/app_router.dart`. Do not assign `window.location.href` for queue,
  profile, onboarding, scope, or review navigation. OAuth redirects and truly
  external destinations remain native browser navigations.
- Selecting a file inside an already-loaded review is an immediate in-page
  jump. It must reuse the rendered diff, perform no fetch or route render, and
  must not use distance-dependent smooth scrolling that makes distant files
  slower to reach.
- Keep the current application shell visible while uncached route data loads.
  Use layout-matched skeletons with stable dimensions; never replace an app
  route with a blank canvas and centered spinner.
- Session initialization runs once per browser runtime. Page classes must not
  independently restore Supabase Auth.
- Profile and entitlement reads are cached for five minutes, GitHub workspace
  data for one minute, public GitHub queue/file reads for two minutes, and one
  PR's live merge snapshot for 15 seconds.
  Mutations must update or invalidate the relevant cache immediately.
- Deduplicate concurrent requests for the same resource. Independent profile
  and entitlement reads should start together rather than form a serial fetch
  chain.
- Heavy review-only dependencies must be loaded on demand — not downloaded on
  landing, onboarding, dashboard, or profile routes. (The web-tree-sitter WASM
  runtime this rule originally targeted was removed 2026-08-31, in favor of an
  LLM-first approach to code understanding — see `BACKEND.md`. Keeping the
  rule for whatever heavy dependency comes next.)
- Best-effort LLM classification starts only after the diff is visible and
  enriches the current review in place. It must never keep a PR route on its
  loading shell or reset the reviewer's scroll position when it completes.
- Cached workspace data may render immediately while freshness is checked.
  Explicit user refresh actions bypass or invalidate the short-lived cache.
- Browser QA for navigation must cover internal links plus browser Back and
  Forward. The `data-route-render-count` attribute on `#output` should increase
  across those transitions; resetting to `1` indicates a full page reload.

### Frontend definition of done

Complete this checklist for every PR that changes browser behavior or visual
UI. Copy the relevant checks into the PR description with the verification
evidence. An item may be marked not applicable only with a short reason.

- [ ] Internal queue, profile, onboarding, scope, and review links stay in the
  same browser runtime; OAuth and external links remain native navigations.
- [ ] Browser Back and Forward restore the correct route, query parameters,
  selected scope, and visible data without a page crash or redirect flash.
- [ ] The current shell remains visible during navigation. No app route shows
  a blank canvas, brand-only loader, or full-page spinner.
- [ ] Cached data renders immediately when valid; background refresh does not
  clear usable content or reset local interaction state.
- [ ] New caches are keyed by authenticated user where appropriate, have an
  explicit freshness lifetime, deduplicate in-flight requests, and are updated
  or invalidated after mutations and explicit refreshes.
- [ ] Independent requests start concurrently. The route does not create an
  avoidable serial chain of auth, profile, entitlement, workspace, and content
  requests.
- [ ] Route-specific libraries, large assets, and analysis runtimes are lazy
  loaded and are absent from routes that do not use them.
- [ ] Loading, success, empty, error, hover, and updated-data states keep stable
  dimensions and do not overlap, overflow, or cause avoidable layout shift.
- [ ] The feature works at desktop and 390 px mobile widths with keyboard
  navigation, visible focus, accessible status text, and reduced motion.
- [ ] `dart analyze`, `dart test`, and a release web build pass.
- [ ] Browser QA covers first load, cached return navigation, Back/Forward,
  slow or failed network behavior, and confirms no new console errors.

### Review guardrails

- Do not introduce a page-level spinner to solve a component-level loading
  problem.
- Do not trade correctness for perceived speed: stale data must remain bounded
  by the documented TTL and explicit refresh must bypass the cache.
- Do not cache one user's profile, entitlement, private repository list, or PR
  data under another user's session.
- Do not add eager startup work without measuring which route needs it.
- Do not use artificial delays, fake progress, or invented status data to make
  a transition appear active.
- When a new backend call is required, define its loading, cached, empty, error,
  retry, and invalidation behavior before wiring it into a page.

## Pull request feed contracts

### Public repository

`GitHubAdapter` calls GitHub's live REST API:

`GET /repos/{owner}/{repo}/pulls?state=open&sort=updated&direction=desc`

Every `PullRequestSummary` requires:

- `number`: integer PR number.
- `title`: non-empty title.
- `updatedAt`: timestamp used for ordering and recency.
- `authorLogin`: GitHub login of the PR author.
- `requestedReviewerLogins`: current requested reviewer logins.
- `reviews`: latest effective review per reviewer, with `login` and normalized
  `state` (`approved`, `changes_requested`, `commented`, or `dismissed`).
- `reviewSyncComplete`: whether review history loaded successfully. A false
  value must render as a scoped synchronization state, not as no activity.

GitHub `404` means missing or private through this unauthenticated path. The
frontend then tries the private-repository feed instead of showing an empty
queue.

### Exact private repository

`GitHubAppPullRequestFeed` calls the deployed Supabase Edge Function named
`github-app-pull-requests`.

Request:

```json
{
  "owner": "akhilsrivatsa",
  "repo": "diffstate"
}
```

Successful response:

```json
{
  "pullRequests": [
    {
      "number": 10,
      "title": "feat(frontend): add agent-context review workspace",
      "updatedAt": "2026-08-29T21:12:26Z",
      "authorLogin": "Bharath180498",
      "requestedReviewerLogins": [],
      "reviews": [
        {"login": "reviewer-login", "state": "approved"}
      ],
      "reviewSyncComplete": true
    }
  ]
}
```

Backend requirements:

- Authenticate the SapphireAI session before accessing the GitHub App.
- Resolve the installation for exactly the requested owner/repository.
- Return every open PR, paginated, newest-updated first.
- Return the latest effective review per reviewer as well as pending reviewer
  assignments; never return an installation token.
- Use ISO-8601 UTC timestamps.
- Return a structured `404` with `error: "not_installed"` and an `installUrl`
  when the GitHub App is not installed.
- Distinguish invalid input (`400`), unauthenticated (`401`), unauthorized
  (`403`), not installed/not found (`404`), and upstream failure (`5xx`).

Individual private PR pages use the separately deployed `github-app-pr-files`
function so a shared review link does not depend on the aggregate queue.

### Live PR control

`GitHubPullRequestControlClient` calls `github-pr-control` in parallel with the
diff load. Its component-level loading state must never replace the review
shell, reset diff scroll, or delay file navigation.

The snapshot includes:

- Pull request identity, head SHA, base/head branches, draft/merged state, and
  GitHub mergeability.
- Every current check run and legacy commit status, including whether each
  check is required when GitHub exposes branch protection to the installation.
- Latest effective review state per reviewer, requested reviewers, and required
  approval counts.
- Viewer permission and capabilities, repository merge methods, and explicit
  merge blockers.
- The open PR stack derived from same-repository base/head branch relationships.
  Downstack PRs appear before the current PR and must merge first.

Mutations send the snapshot's `headSha` as `expectedHeadSha`. A stale tab must
receive `409 head_changed` and refresh instead of acting on a newer revision.
Approvals, change requests, branch updates, and merges require an explicit
human click; merge additionally requires an inline confirmation. Successful
mutations update the PR snapshot and cached workspace summary from the same
response, then invalidate both for background revalidation.
The backend must compare GitHub logins case-insensitively and reject approvals
or change requests when the signed-in viewer authored the pull request. The UI
mirrors this rule with disabled review controls, but it is never the authority.
Approval responses include a fresh snapshot so a newly satisfied approval gate
enables merge in place. Each stack layer uses the repository's allowed squash,
merge-commit, or rebase method; SapphireAI guides branch-derived stacks from the
lowest open PR upward and never submits an unverified batch merge.

### Authenticated workspace

`GitHubWorkspaceClient` calls `github-app-workspace` with the current GitHub
OAuth provider token in `x-github-token`. The function uses that token to
verify the GitHub viewer and organization membership and to enumerate public
repositories the viewer owns or collaborates on. Private repository contents
come only through short-lived GitHub App installation tokens. The provider
token is retained only in the reviewer's local browser session; the backend
must not persist or log it. Installation tokens must never leave the backend.

The response shape is:

```json
{
  "viewerLogin": "bharath",
  "grantedScopes": ["read:org", "repo"],
  "oauthScopeMetadataAvailable": true,
  "installUrl": "https://github.com/apps/diffstate-reviews/installations/new",
  "accounts": [
    {
      "login": "acme",
      "type": "Organization",
      "avatarUrl": "https://avatars.githubusercontent.com/...",
      "accessKind": "organization",
      "installed": true,
      "repositoryCount": 4
    }
  ],
  "repositories": [
    {
      "owner": "acme",
      "name": "api",
      "private": true,
      "url": "https://github.com/acme/api",
      "defaultBranch": "main"
    }
  ],
  "pullRequests": [
    {
      "owner": "acme",
      "repo": "api",
      "repositoryPrivate": true,
      "number": 42,
      "title": "Add organization queue",
      "updatedAt": "2026-08-30T20:00:00Z",
      "url": "https://github.com/acme/api/pull/42",
      "authorLogin": "bharath",
      "requestedReviewerLogins": ["akhil"]
    }
  ],
  "warnings": []
}
```

The backend must enumerate only the signed-in viewer's personal installation
and installations owned by organizations returned by GitHub's `/user/orgs`
API. It must not expose another user's personal installation merely because a
repository is public or its slug is known. Partial repository failures belong
in `warnings`; valid repositories and PRs should still render. The GitHub
numeric user id from `/user` must match the GitHub identity stored on the
Supabase Auth user; validating the two bearer tokens independently is not
enough.

## Pull request file contract

The existing `github-app-pr-files` function accepts:

```json
{ "owner": "OWNER", "repo": "REPO", "number": 10 }
```

It currently returns `files` with `path` and nullable `diffText`. The preferred
next contract also returns trusted full content for the agent-context manifest,
or a short-lived backend URL for it. The current frontend can reconstruct a
newly added manifest from a complete patch, but must reject modified or
truncated manifests when full content is unavailable.

## Agent context contract

The frontend exposes the same shape regardless of where it came from:

- Agent/model identity and capture time.
- Originating prompt and prompt version.
- Concise reasoning and outcome summaries.
- Provenance: agent-generated, human-edited, or mixed.
- Observable prompt, plan, tool, decision, edit, and check events.
- Evidence references, confidence, and human/agent disagreements.

**Source, updated 2026-08-29**: for any real PR with persistence enabled, this
now comes from Supabase (`ai_contexts` and its two child tables,
`supabase/migrations/0003_ai_contexts.sql`) via `loadAgentContextFromSupabase`
in `app/lib/agent_context_supabase.dart`, matched to a diff chunk by
`matchDiffChunk()` (extracted out of `agent_context_manifest.dart`, shared by
both sources). This replaced the original `.diffstate/agent-context.json`
git-committed sidecar as the real path: that file had no access control at
all — see `BACKEND.md`'s "Phase 11" section for why that stopped being
acceptable. The sidecar file and `loadAgentContextManifest` still exist and
are still used, but only as the fallback for preview mode (`?preview=1`),
which explicitly skips persistence and so has no `pull_request_id` to key a
Supabase read off.

A real capture tool now exists too (`capture/`, phase 11B) — see
`docs/changes/0011-agent-context-capture-cli.md` and
`docs/changes/0012-agent-context-supabase-storage.md`.

## Required verification

Every frontend PR must run:

```sh
cd app
dart format --output=none --set-exit-if-changed lib test web
dart analyze
dart test
dart pub global run webdev build --release
```

User-facing changes also require browser QA against a real PR plus desktop and
390 px layouts. Demo-route QA is supplemental and cannot replace real data QA.

## Authentication and profiles

- Supabase project: `vtndflbwyjhpxdmuxzlb`.
- GitHub OAuth is the only account entry point. The same flow signs in existing
  users and creates first-time Supabase Auth users; do not build a parallel
  password store in the frontend.
- OAuth requests `read:org repo`. `read:org` verifies organization membership;
  `repo` lets review, update-branch, and merge actions be attributed to the
  signed-in human. Repository reads still prefer explicitly installed GitHub
  App installations, which keeps read access repository-scoped.
- Public repositories shared with the viewer must remain selectable when their
  account has `installed: false` and a non-zero `repositoryCount`. In that
  state, offer App installation as an upgrade for private access rather than
  blocking the public queue.
- `accessKind` is `personal`, `organization`, or `shared`. A `shared` account is
  an outside owner discovered through a public collaborator repository or a
  GitHub App installation where GitHub confirms repository-level collaborator
  access. Do not show the viewer an installation action for that account; the
  owner controls installation scope.
- Private outside-owner repositories are returned only when the owner has
  installed the App on that repository and GitHub confirms the viewer can read
  it. The OAuth `repo` scope is for user-attributed write actions, not a reason
  to bypass the installation boundary when building the workspace.
- The OAuth callback returns to the exact dashboard or PR route the user
  started from, including the root onboarding route. Auth callback parameters
  are exchanged once and removed before route selection.
- Supabase access-token refreshes may omit GitHub's provider token. The client
  retains that token separately from the refreshed session so authenticated
  workspace sync does not degrade into an unexpected reconnect loop.
- OAuth scope metadata is advisory, not a session-validity signal. GitHub App
  user access tokens legitimately return an empty `X-OAuth-Scopes` value. An
  empty or absent scope header must be treated as unknown capability and the
  requested GitHub operation must be allowed to determine authorization. Show
  Reconnect GitHub only for a missing/invalid token or an explicit OAuth scope
  set that lacks the required repository write scope.
- Browser sessions are origin-scoped. Production, each Vercel preview host,
  `127.0.0.1:8080`, and `127.0.0.1:8081` cannot share local storage, so the
  first visit to each environment may require sign-in. Navigation within one
  origin must never require another sign-in.
- Supabase Auth owns credentials, provider identities, and sessions.
- `public.profiles` is the app-facing user record. It stores the user id,
  GitHub login, display name, avatar URL, timestamps, `plan`, trial start/end,
  selected repository owner/name pair, role, company, and default review focus.
- The authenticated profile view uses `?view=profile` and must retain the
  current repository/scope parameters so returning to the review queue does not
  reset the user's workspace context. It is linked from onboarding, queue, and
  PR-review account surfaces.
- GitHub login and avatar are provider-owned fields and may refresh on session
  sync. Editable profile fields must survive that refresh; never overwrite a
  customized display name with GitHub metadata during routine synchronization.
- `review_focus` is a preference, not an authorization decision. Supported
  values are `balanced`, `correctness`, `security`, `performance`, and
  `maintainability`.
- Profile RLS is owner-only: `auth.uid() = profiles.id` for select, insert, and
  update. Never authorize repository access from editable user metadata.
- Repository selection is a preference, not authorization. Every workspace
  load must re-derive available repositories from the signed-in GitHub viewer
  and current GitHub App installations.
- Profiles and review-state rows are user-specific. Akhil and Bharath can open
  the same PR while retaining independent profile and review-state records.
- Profile synchronization is best effort and must not prevent a user from
  viewing a public pull request when the profile API is temporarily unavailable.
- Profile forms must normalize optional text, enforce the database's 80
  character limit, expose pending/success/error states, and never render another
  user's profile data.
- Sign-in controls must show a pending state, reject duplicate clicks, render a
  recoverable error, and never leave an unhandled promise rejection.

## Reviewer assignment

- Reviewer selection must use GitHub's live repository collaborator directory.
  Do not infer eligibility from the organization's full member list or from
  cached profile data. This includes direct collaborators, outside
  collaborators, and members whose access comes through a GitHub team.
- GitHub is the authorization authority. The signed-in requester needs
  repository write access, and every selected reviewer must still have access
  when the request is submitted. The backend must revalidate both conditions;
  hiding the picker in the frontend is not an authorization boundary.
- Review requests must use the signed-in user's GitHub token so notifications
  and audit history identify the human requester. The GitHub App installation
  token may be used for the read-only collaborator directory.
- The reviewer picker must support type-ahead filtering, multiple selection,
  keyboard focus, pending-request visibility, prior-review context, disabled
  submission with no selection, and a clear pending/result state.
- Opening the picker and selecting a reviewer are local interactions. They must
  update the existing DOM immediately and must not fetch data or rebuild the
  complete pull request control surface.
- Already-requested reviewers stay visible but cannot be submitted twice.
  Reviewers who previously submitted a decision can be selected again because
  GitHub supports re-requesting a review after new changes.
- `github-pr-control` must return `viewer.canRequestReview`,
  `assignableReviewers`, and `requestedReviewers`, and must return a fresh
  synchronized snapshot after a successful request so every surface stays
  consistent.
- On wide review layouts, the file workspace and GitHub control rail are
  independent scroll regions. Wheel or trackpad input over checks, reviewers,
  approvals, or merge controls must never move the file diff underneath it.

## Review intelligence workspace

- A pull request has four stable views: `Change map`, `Files`, `Discussion`,
  and `Validation`. Switching views is a local DOM interaction and must never
  reload the route, re-fetch the PR, or reset review decisions.
- `Files` remains the default view. File links in the left rail and change-map
  arcs must activate `Files` before scrolling to their target.
- The change map is derived only from loaded files, review sections, decisions,
  and captured agent context. It must not invent semantic relationships or
  claim AI analysis that the backend did not provide.
- Discussion uses live GitHub reviews and pending reviewer requests. Until a
  comments contract exists, show one compact `Needs backend data` row for
  inline conversation threads rather than rendering sample comments.
- Validation uses live GitHub checks and a deterministic changed-surface
  inventory. Until a test-plan contract exists, show one compact backend-data
  row for authored steps and check annotations rather than fabricating test
  results.
- The queue search filters already-loaded pull requests immediately by title,
  number, author, owner, and repository. It must not issue a request per
  keystroke or rebuild the dashboard.
- Recently pushed branches, agent sessions, and test insights are visible as
  future workspace destinations but remain explicitly non-interactive while
  their backend contracts are unavailable.
- On phones, the review workspace and tabs appear before GitHub controls. The
  approval and merge surface follows the review content in reading order.
- Backend-dependent UI uses the shared `Needs backend data` treatment. Never
  disguise fixture data as synchronized product data.

## Deployment

Vercel is the current host. Production and preview deployments use separate
Vercel projects so unmerged work cannot replace the live application.

- Production project: `bharath-raghunaths-projects/sapphire-ai`
- Production URL: `https://sapphire-ai-review.vercel.app`
- Preview project: `bharath-raghunaths-projects/sapphire-ai-preview`
- Every push to `master` runs verification and deploys production.
- Every same-repository pull request gets an isolated preview deployment and a
  preview URL in a single updated PR comment.

[`deployment.md`](deployment.md) is the authoritative deployment runbook. It
documents the GitHub Actions workflows, required `VERCEL_TOKEN` secret, local
preview and production commands, OAuth redirect URLs, and rollback process.

To create a preview of the current checkout without affecting production:

```sh
./scripts/deploy-vercel-preview.sh
```

Supabase Auth URL Configuration must use
`https://sapphire-ai-review.vercel.app` as the Site URL and allow both
production and preview deployment hosts. `https://diffstate.vercel.app` is a
permanent compatibility redirect, not the canonical application URL. Local
development should also allow `http://127.0.0.1:*/**` and
`http://localhost:*/**`. The GitHub OAuth provider must use the dedicated OAuth
App named `SapphireAI`; its callback is
`https://vtndflbwyjhpxdmuxzlb.supabase.co/auth/v1/callback`. Keep the client
secret in GitHub and Supabase only, never in the repository or frontend build.

Database and Edge Function deployment is separate from Vercel:

```sh
npx --yes supabase@2.116.0 login
npx --yes supabase@2.116.0 link --project-ref vtndflbwyjhpxdmuxzlb
npx --yes supabase@2.116.0 db push --linked
npx --yes supabase@2.116.0 functions deploy github-app-pull-requests --use-api
npx --yes supabase@2.116.0 functions deploy github-pr-control --use-api
```

The profile migration must be applied before releasing frontend profile sync.
Deploying the Vercel frontend alone does not modify anything under `supabase/`.
