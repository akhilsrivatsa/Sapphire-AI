# Progress

## Done
- Dart SDK installed (`brew install dart-sdk`)
- `app/` — Dart web project (`package:web`, not Flutter), deps: `supabase`, `http`, `crypto`
- `app/lib/models.dart` — `ReviewStatus`, `DiffChunk`, `Section`
- `app/lib/diff.dart` — splits a file's raw diff text into chunks, computes stable ids, flags trivial chunks
- `app/lib/adapters/code_host.dart` — platform-neutral `CodeHostAdapter` interface + `ChangedFile` shape
- `app/lib/adapters/github_adapter.dart` — GitHub implementation of that interface (fetches PR files, paginated)
- `app/lib/supabase_client.dart` — written, but not wired into anything yet (see "Parked" below)
- `app/lib/review_page.dart` + `app/web/main.dart` — roadmap steps 1–3:
  - parses `owner`/`repo`/`pr` from the URL, fetches the PR via `GitHubAdapter`, splits into sections via `diff.dart`
  - renders section-level LGTM / Needs changes / Deferred buttons; progress counts per file and overall
  - review decisions persist to browser local storage (`app/lib/local_storage.dart`), restored on reload
- Roadmap step 4: jump-to-file nav list, GitHub's existing file order (no custom sort — deferred, see DESIGN.md), position-based anchor ids. Verified against a 2-file test PR.
- Repo: public, https://github.com/akhilsrivatsa/diffstate. Test PR for manual checks: #1 (now has 2 files, for multi-file testing).

## In flight
- Roadmap step 5 (quick-approve for trivial sections) — not started.

## Parked (deliberate, not forgotten)
- **Supabase**: no project created yet. Deferred until local-storage version works — will replace local storage for persistence + add sign-in at that point.
- **Sign-in with GitHub**: not needed until Supabase is back in (nothing to sign into right now).
- **GitLab adapter**: architecture supports it (`CodeHostAdapter`), not built.
- **AI filtering / within-diff relationship suggestions**: needs a Gemini API key (free tier, user's own) + one Supabase Edge Function to hold it. Not started.
- **Private repos**: needs a GitHub App + Edge Function. Not started.
- **Multi-reviewer visibility**: decided against for v0 — review state stays private per reviewer.

## Renamed along the way
- `Hunk` → `DiffChunk`, `anchorHash` → `stableId`, `patch` → `diffText` (jargon cleanup)
- Old single `github.dart` split into `diff.dart` + `adapters/` (platform-agnostic parsing vs. GitHub-specific fetching)
