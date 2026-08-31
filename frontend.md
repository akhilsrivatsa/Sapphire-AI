# SapphireAI frontend

SapphireAI is the product name. `diffstate` remains the repository, Dart
package, local-storage namespace, and current Vercel project slug so existing
links and persisted sessions continue to work.

This document is the working contract for the browser application in `app/`.
It records what the frontend owns, the product and engineering standards it
must preserve, and the data it expects from backend components. Update it when
a frontend/backend boundary changes.

## Current product surface

- The root route is an authenticated pull request workspace with repository,
  GitHub account/organization, and all-accessible scopes.
- `?owner=OWNER&repo=REPO` selects one repository and remains the public-data
  fallback when that repository is not installed for the signed-in user.
- `?scope=owner&workspace_owner=OWNER` aggregates installed repositories for
  one verified GitHub user or organization. `?scope=all` aggregates every
  installation the signed-in user is authorized to enumerate.
- `?owner=OWNER&repo=REPO&pr=NUMBER` opens one real pull request for review.
- `?demo=agent-context` is the only fixture route. Demo content must never be
  used as a fallback for the dashboard or a real PR route.
- `?preview=1` skips persistence for local review QA; it does not replace the
  requested PR with fixture data.
- Review state is stored per reviewer through Supabase on authenticated routes.
- Agent context is supplied by `.diffstate/agent-context.json` at the PR head.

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
- Do not nest cards. Use full-width bands for page structure and cards only for
  repeated PR or review items where a boundary is useful.
- At 390 px, page-level horizontal overflow is not allowed. Code and dense
  control groups may use their own local scrolling regions.
- Keep motion purposeful and brief, and disable nonessential animation when
  the user requests reduced motion.
- Show concise reasoning summaries and observable events. Never request, store,
  or display private hidden chain-of-thought.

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
      "requestedReviewerLogins": ["reviewer-login"]
    }
  ]
}
```

Backend requirements:

- Authenticate the SapphireAI session before accessing the GitHub App.
- Resolve the installation for exactly the requested owner/repository.
- Return every open PR, paginated, newest-updated first.
- Return only the fields above; never return an installation token.
- Use ISO-8601 UTC timestamps.
- Return a structured `404` with `error: "not_installed"` and an `installUrl`
  when the GitHub App is not installed.
- Distinguish invalid input (`400`), unauthenticated (`401`), unauthorized
  (`403`), not installed/not found (`404`), and upstream failure (`5xx`).

Individual private PR pages use the separately deployed `github-app-pr-files`
function so a shared review link does not depend on the aggregate queue.

### Authenticated workspace

`GitHubWorkspaceClient` calls `github-app-workspace` with the current GitHub
OAuth provider token in `x-github-token`. The function uses that token only to
verify the GitHub viewer and organization membership. Repository contents come
through short-lived GitHub App installation tokens and neither token may be
stored, logged, or returned.

The response shape is:

```json
{
  "viewerLogin": "bharath",
  "grantedScopes": ["read:org"],
  "installUrl": "https://github.com/apps/diffstate-reviews/installations/new",
  "accounts": [
    {
      "login": "acme",
      "type": "Organization",
      "avatarUrl": "https://avatars.githubusercontent.com/...",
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
- OAuth requests `read:org` so the backend can verify private organization
  membership. It deliberately does not request `repo`; repository contents are
  read only through explicitly installed GitHub App installations.
- The OAuth callback returns to the exact dashboard or PR route the user
  started from. Auth callback parameters are removed after exchange.
- Supabase Auth owns credentials, provider identities, and sessions.
- `public.profiles` is the app-facing user record. It stores only the user id,
  GitHub login, display name, avatar URL, and timestamps.
- Profile RLS is owner-only: `auth.uid() = profiles.id` for select, insert, and
  update. Never authorize repository access from editable user metadata.
- Profiles and review-state rows are user-specific. Akhil and Bharath can open
  the same PR while retaining independent profile and review-state records.
- Profile synchronization is best effort and must not prevent a user from
  viewing a public pull request when the profile API is temporarily unavailable.
- Sign-in controls must show a pending state, reject duplicate clicks, render a
  recoverable error, and never leave an unhandled promise rejection.

## Deployment

Vercel is the current production host. Deployments use a local Dart release
build and Vercel's prebuilt output format, so Vercel does not need Dart in its
remote build image and generated JavaScript is not committed to Git.

- Project: `bharath-raghunaths-projects/diffstate`
- Production URL: `https://diffstate.vercel.app`
- Initial production deployment: `dpl_GyzjT7qLHKweGLQKEX82kRCipivX`
- Initial SapphireAI production deployment: `dpl_3JTZpv6atvyaizHALdXbqgj2xdkv`
- Latest integrated production deployment: `dpl_FXHyfWBovkrocomGBRfFhnRGoSSt`
- Verified on 2026-08-29 with `dart-lang/http#1917` and seven live sections.
- Verified on 2026-08-30 with the real private `akhilsrivatsa/diffstate#1`
  queue, agent context, profile persistence, and a clean OAuth callback URL.

Prerequisites:

- Dart SDK compatible with `app/pubspec.yaml`.
- An authenticated Vercel account with access to the `diffstate` project.
- Node.js/npm for the pinned Vercel CLI invocation.

First-time project setup:

```sh
npx --yes vercel@59.10.0 project add diffstate
npx --yes vercel@59.10.0 link --yes --project diffstate
```

Build and deploy production:

```sh
./scripts/deploy-vercel-production.sh
```

The script runs `dart pub get` and `webdev build --release`, then writes the
HTML, JavaScript, CSS, and favicon to `.vercel/output/static`. It copies that
artifact and the local project linkage into a temporary metadata-free directory
before invoking Vercel. This is required because the private GitHub repository
is collaborator-owned and Vercel Hobby otherwise blocks the release as private
repository collaboration based on Git commit metadata. `.vercel/` remains
local project state and must never be committed. Use `vercel inspect URL` after
a deployment and verify the production URL against a real private and public PR.

Supabase Auth URL Configuration must use `https://diffstate.vercel.app` as the
Site URL and allow `https://diffstate.vercel.app/**`. Local development should
also allow `http://127.0.0.1:*/**` and `http://localhost:*/**`. The GitHub OAuth
provider must use the dedicated OAuth App named `SapphireAI`; its callback is
`https://vtndflbwyjhpxdmuxzlb.supabase.co/auth/v1/callback`. Keep the client
secret in GitHub and Supabase only, never in the repository or frontend build.

Database and Edge Function deployment is separate from Vercel:

```sh
npx --yes supabase@2.116.0 login
npx --yes supabase@2.116.0 link --project-ref vtndflbwyjhpxdmuxzlb
npx --yes supabase@2.116.0 db push --linked
npx --yes supabase@2.116.0 functions deploy github-app-pull-requests --use-api
```

The profile migration must be applied before releasing frontend profile sync.
Deploying the Vercel frontend alone does not modify anything under `supabase/`.

### Legacy GitHub Pages

`.github/workflows/deploy.yml` is retained as a legacy deployment path but is
currently blocked. It builds successfully and then fails because GitHub Pages
is not enabled for the repository.

Current deployment status (2026-08-29): the PR #10 build job succeeded and
produced a Pages artifact, but deployment failed because GitHub Pages is not
enabled for the repository. An owner/admin must open repository **Settings >
Pages**, select **GitHub Actions** as the source, and rerun the failed workflow.
The account used to create PR #10 can merge but receives `404` for Pages
settings, so it cannot perform that administrative step.
