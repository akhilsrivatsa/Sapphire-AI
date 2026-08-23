# Progress

## Done
- Dart SDK installed (`brew install dart-sdk`)
- `app/` — Dart web project (`package:web`, not Flutter), deps: `supabase`, `http`, `crypto`
- `app/lib/models.dart` — `ReviewStatus`, `DiffChunk`, `Section`
- `app/lib/diff.dart` — splits a file's raw diff text into chunks, computes stable ids, flags trivial chunks
- `app/lib/adapters/code_host.dart` — platform-neutral `CodeHostAdapter` interface + `ChangedFile` shape
- `app/lib/adapters/github_adapter.dart` — GitHub implementation of that interface (fetches PR files, paginated)
- `app/lib/supabase_client.dart` — written, but not wired into anything yet (see "Parked" below)

## In flight
- The actual review page (real `app/web/main.dart` — currently just leftover test code):
  - parse `owner`/`repo`/`pr` from the URL
  - fetch PR files (`GitHubAdapter`) → split into chunks (`diff.dart`)
  - read/write review decisions to **browser local storage** (not Supabase yet — see Parked)
  - render: file list, section controls (LGTM / Needs changes / Deferred), quick-approve for trivial chunks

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
