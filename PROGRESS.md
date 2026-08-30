# Progress

## Done
- Dart SDK installed (`brew install dart-sdk`)
- `app/` — Dart web project (`package:web`, not Flutter), deps: `supabase`, `http`, `crypto`
- `app/lib/models.dart` — `ReviewStatus`, `DiffChunk`, `Section`
- `app/lib/diff.dart` — splits a file's raw diff text into chunks, computes stable ids, flags trivial chunks
- `app/lib/adapters/code_host.dart` — platform-neutral `CodeHostAdapter` interface + `ChangedFile` shape
- `app/lib/adapters/github_adapter.dart` — GitHub implementation of that interface (fetches PR files, paginated)
- `app/lib/review_page.dart` + `app/web/main.dart` — roadmap steps 1–3:
  - parses `owner`/`repo`/`pr` from the URL, fetches the PR via `GitHubAdapter`, splits into sections via `diff.dart`
  - renders section-level LGTM / Needs changes / Deferred buttons; progress counts per file and overall
- Roadmap step 4: jump-to-file nav list, GitHub's existing file order (no custom sort — deferred, see DESIGN.md), position-based anchor ids. Verified against a 2-file test PR.
- Roadmap step 5: one-click "Quick approve" button on trivial sections, sets status straight to LGTM. Built on its own branch + real PR (#2) instead of committing straight to master — first use of that workflow; also gives more realistic test data than synthetic fixture files going forward. Verified against a genuinely isolated trivial file (multi-commit edits to an existing file merge into one hunk in GitHub's base→head diff, which isn't trivial — learned this while testing).
- **v0 complete** — all 5 roadmap steps done.
- `extension/` — roadmap step 6, merged (PR #3). Vanilla JS Manifest V3, floating "Review in SapphireAI" button on GitHub PR pages, links to the app with owner/repo/pr.
- Roadmap step 7, merged (PR #4): real persistence via Supabase (project created, schema applied) + GitHub sign-in (zero scopes). Review state now lives in the database, tagged to whoever's signed in, instead of browser local storage (`local_storage.dart` deleted). See `docs/changes/0004-supabase-persistence.md` for the full writeup.
- `docs/changes/` — new convention: a plain-language explainer doc per feature PR, written before asking to merge, so review isn't blind. Recorded in `CLAUDE.md`.
- **App is deployed and live**: https://diffstate.vercel.app — Vercel project `bharath-raghunaths-projects/diffstate`, deployed from a locally verified Dart release build through Vercel's prebuilt output format. The extension points to this production URL. GitHub Pages is retained only as a blocked legacy path because Pages is disabled for the repository.
- Two bug fixes found via the live deployment, both direct-to-master (small fixes, not feature-branch-worthy):
  - `review_page.dart` had no error handling around the Supabase persistence calls — a failure there hung the page forever on "Loading…" instead of showing an error. Now wrapped in try/catch like the GitHub fetch already was.
  - RLS on `pull_requests`/`sections` only granted `insert`+`select`, but `upsert()` does an update when a matching row already exists (e.g. reopening a PR loaded during earlier local testing) — no policy allowed that, silently blocked. Fixed via `supabase/migrations/0002_fix_upsert_rls.sql` (added `update` policies).
- **UI redesign merged (PR #6)**: light theme, persistent sidebar (grouped Needs attention/Pending/Reviewed), main content grouped by folder (collapsible), colored progress badges ("N left"/"Done") consistent everywhere, light diff panel with grouped consecutive lines. Went through several rounds of live feedback, not one shot — see `docs/changes/0006-modern-ui-redesign.md` for the full history of what changed and why. Redeployed live.
- **Private repo support merged (PR #7), roadmap phase 10**: a GitHub App ("DiffState Reviews", separate from the sign-in OAuth App) + a Supabase Edge Function (`github-app-pr-files`) holding its private key. Public repos unaffected — still unauthenticated, direct from the browser; private repos fall back to the App-based path automatically, with a clear "install DiffState" prompt if the App isn't on that repo yet. See `docs/changes/0007-private-repo-support.md`. Verified end to end against a real private repo.
- **Phase 9 merged (PR #8): tree-sitter code classification + within-diff relationship suggestions**. Decided on tree-sitter (deterministic parsing) over an LLM call — see DESIGN.md item 9 for why. Fetches each changed file's real content, parses it, labels sections by what kind of code they touch (function/class/variable), and links sections that plausibly relate to each other by name — surfaced as badges/chips in the UI. Public repos only so far. Verified via unit tests on the classification logic (10/10 passing); **not** verified end-to-end against a real PR in a live browser — a hand-driven headless-Chrome attempt to do that ran into repeated environment issues (and briefly killed the real Chrome browser on the build machine, no data lost) and was abandoned in favor of unit tests. See `docs/changes/0008-tree-sitter-code-classification.md`. Worth a manual pass in a real browser before relying on this feature's output.
- **Assigned-PRs dashboard merged (PR #9)**: a new landing page (shown whenever the URL doesn't carry a full owner/repo/pr) listing every open PR in one hardcoded repo, filterable (All / Needs your review / Submitted by you) using GitHub's PR-list endpoint. Also fixed a real bug this surfaced: `package:supabase` never persisted the signed-in session across page loads, so clicking a PR row re-prompted for sign-in — now saved to local storage and restored on load. Loading screens on both pages replaced with a branded card instead of a bare spinner. Public repo only, one repo hardcoded — see `docs/changes/0009-assigned-prs-dashboard.md`. Verified live in a real browser at each stage of the rework.
- **Agent-context review workspace merged (PR #10)**: upgraded responsive review UI, provenance filters, evidence/activity drawer, explicit reviewer identity, local preview mode, and real `.diffstate/agent-context.json` data. See `docs/changes/0010-agent-context-ui.md`.
- **Live PR feed contract merged (PR #11)**: dashboard repository selection now follows `?owner=...&repo=...`; public queues use GitHub's live paginated API; private queues have a typed, separately deployable backend contract and explicit unavailable/install states instead of fixture fallback. Frontend standards and backend obligations live in `frontend.md`.
- Repo: public, https://github.com/akhilsrivatsa/diffstate. Fixture PR: #1 (multiple test files, not meant to be merged). PRs #2–#9 all merged.

## In flight
- **SapphireAI rebrand and auth hardening**: new sapphire identity, resilient GitHub OAuth states, owner-only Supabase profiles, a live private-repository PR-feed function, and full Vercel browser verification.
- **Merge-from-DiffState**: code written (GitHub App adapter method, review-page UI with a confirm step and a "every section reviewed, none Needs changes" gate, a new Supabase Edge Function, a shared JWT/installation-token helper module) but not yet committed to its own branch. Needs two manual steps before it can even be tested: the GitHub App's "Pull requests" permission needs to go from read-only to read & write (and existing installations re-approved), and the Edge Functions need deploying via the Supabase CLI. Not started on those steps yet.

## Parked (deliberate, not forgotten)
- **GitLab**: explicitly dropped, not deferred — decided to focus on GitHub only. `CodeHostAdapter` still architecturally supports adding it later if that ever changes.
- **Multi-reviewer visibility**: decided against for v0 — review state stays private per reviewer.
- **AI context capture backend** (phase 11, DESIGN.md): the frontend experience is now defined in phase 11A, but chat listening/import, storage, AI-vs-human edit detection, and real-PR wiring still need a design decision on which agent/editor to support first.

## Renamed along the way
- `Hunk` → `DiffChunk`, `anchorHash` → `stableId`, `patch` → `diffText` (jargon cleanup)
- Old single `github.dart` split into `diff.dart` + `adapters/` (platform-agnostic parsing vs. GitHub-specific fetching)
