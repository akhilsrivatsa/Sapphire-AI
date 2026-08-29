# PR #9: Assigned-PRs dashboard

## What problem this solves

Until now, opening DiffState required already having a specific PR link in hand (from the browser extension button, or typed in manually). There was no way to just open the app and see "what's waiting on me right now." This adds that landing view, scoped to one repo for now.

## What changed

**`app/lib/adapters/code_host.dart`** — new `PullRequestSummary` (number, title, updated-at), a lightweight shape for listing PRs, separate from `ChangedFile` since a list of many PRs shouldn't need to fetch every file in every one.

**`app/lib/adapters/github_adapter.dart`** — two new methods, `fetchAssignedPullRequests` and `fetchAuthoredPullRequests`, both backed by a shared private `_searchPullRequests(query)` that calls GitHub's search API (`GET /search/issues`). The only difference between the two is the search qualifier: `review-requested:USER` vs. `author:USER`. Works unauthenticated for public repos, same rate limits as the existing PR-file fetch.

**`app/lib/dashboard_page.dart`** (new) — the page itself. Same sign-in gate as `ReviewPage` (identity-only GitHub sign-in, nothing new required). Once signed in, reads the GitHub username straight from the session (`user_metadata.user_name`, which Supabase's GitHub OAuth already populates — no new API call needed for this), fetches both lists in parallel, and renders two labeled sections: "Needs your review" and "Submitted by you," each newest-updated first. Each row links straight into the existing review page (`?owner=...&repo=...&pr=N`).

**`app/web/main.dart`** — routing changed: a URL with a full `owner`/`repo`/`pr` still opens `ReviewPage` exactly as before; anything else now shows `DashboardPage` instead of the old "open this page with `?owner=...`" placeholder message.

## How it fits together

```
open the app
  │
  ├─ URL has ?owner=&repo=&pr= → ReviewPage (unchanged)
  │
  └─ anything else → DashboardPage
                        │
                        ├─ fetchAssignedPullRequests(owner, repo, username)  ─┐
                        │                                                     ├─ Future.wait (parallel)
                        └─ fetchAuthoredPullRequests(owner, repo, username)  ─┘
                        │
                        → two lists, each linking to the same ReviewPage URLs as always
```

## Worth understanding, not obvious from a skim

- **Scoped to one hardcoded repo on purpose.** `main.dart` hardcodes `akhilsrivatsa/diffstate` for now rather than exposing a repo picker — this was an explicit scope decision to ship the core "what needs my attention" view first. DESIGN.md's parked "assigned-PRs dashboard" note already describes the fuller multi-repo version this could grow into.
- **Public repos only, same as the tree-sitter classification work.** GitHub's search API needs real auth to search private repos; the current zero-scope sign-in can't do that. Extending this to private repos would need to go through the existing GitHub App path instead (same as `GitHubAppAdapter` does for file fetching) -- not done here.
- **No new sign-in scope needed.** The GitHub username used to build the search query comes from `user_metadata.user_name` on the already-signed-in Supabase session -- populated automatically by Supabase's GitHub OAuth integration, not something this PR had to add.

## What was actually tested

- `dart analyze` clean.
- The single-list version (just "needs your review") was manually verified live in a real browser before the "submitted by you" list was added -- confirmed real PR data rendered and clicking a row opened the existing review page correctly.
- The two-list version in this PR (both "needs your review" and "submitted by you") has **not** been re-verified live since the split -- worth a quick manual check before merging.
