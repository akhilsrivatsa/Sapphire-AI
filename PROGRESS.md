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
- `extension/` — roadmap step 6, merged (PR #3). Vanilla JS Manifest V3, floating "Review in DiffState" button on GitHub PR pages, links to the app with owner/repo/pr. App URL still hardcoded to `localhost:8080` — needs updating once the app is deployed somewhere real.
- Roadmap step 7, merged (PR #4): real persistence via Supabase (project created, schema applied) + GitHub sign-in (zero scopes). Review state now lives in the database, tagged to whoever's signed in, instead of browser local storage (`local_storage.dart` deleted). See `docs/changes/0004-supabase-persistence.md` for the full writeup.
- `docs/changes/` — new convention: a plain-language explainer doc per feature PR, written before asking to merge, so review isn't blind. Recorded in `CLAUDE.md`.
- Repo: public, https://github.com/akhilsrivatsa/diffstate. Fixture PR: #1 (multiple test files, not meant to be merged). PRs #2–#4 all merged.

## In flight
- Nothing currently in progress.

## Still open
- Deployment — app only runs locally via `webdev serve`; the extension's link and any real usage depend on your machine being on. Was deferred until Supabase landed (done now) — worth doing next.

## Parked (deliberate, not forgotten)
- **GitLab adapter**: architecture supports it (`CodeHostAdapter`), not built.
- **AI filtering / within-diff relationship suggestions**: needs a Gemini API key (free tier, user's own) + one Supabase Edge Function to hold it. Not started.
- **Private repos**: needs a GitHub App + Edge Function. Not started.
- **Multi-reviewer visibility**: decided against for v0 — review state stays private per reviewer.

## Renamed along the way
- `Hunk` → `DiffChunk`, `anchorHash` → `stableId`, `patch` → `diffText` (jargon cleanup)
- Old single `github.dart` split into `diff.dart` + `adapters/` (platform-agnostic parsing vs. GitHub-specific fetching)
