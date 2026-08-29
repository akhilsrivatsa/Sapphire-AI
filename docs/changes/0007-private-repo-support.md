# PR #7: Private repo support via GitHub App

## What problem this solves

Until now, DiffState could only see public repos — it fetched PR data unauthenticated, directly from the browser, and GitHub simply refuses (404) to serve private repo data to an unauthenticated request. Most real engineering work happens in private repos, so this was the biggest real-world usability gap: the tool worked, but only for the kind of repos people use it on least.

## What changed

**A new GitHub App** ("DiffState Reviews") exists now, separate from the OAuth App used for sign-in. This is the thing a company installs and picks specific repos to grant access to — a much more deliberate, scoped grant than the zero-scope sign-in, which never touches repo permissions at all. Set up outside the repo (not something checked in): read-only Contents + Pull requests permissions, no webhook.

**A new Supabase Edge Function**, `supabase/functions/github-app-pr-files/`, is the only place the App's private key is allowed to exist. Given an owner/repo/PR number, it:
1. Builds a short-lived JWT proving "I am this GitHub App" (signed with the App's private key — capped at 10 minutes by GitHub's own rules).
2. Asks GitHub whether the App is installed on that repo. If not, returns a `not_installed` response with the install URL.
3. If it is installed, exchanges for a real (installation-scoped, ~1hr) access token — scoped only to whatever repos that specific installation was granted, nothing broader.
4. Fetches the PR's files with that token, same shape as the existing public-repo fetch, and returns just the file data.

The browser never sees the installation token itself, only the final result — meaningfully more secure than handing the browser a token that could read the whole repo for an hour if it leaked (e.g. via a browser extension, a compromised dependency, etc.).

**`app/lib/adapters/github_app_adapter.dart`** (new) — calls that Edge Function via Supabase's functions client. Throws a new `GitHubAppNotInstalled` exception (carrying the install URL) when the App isn't on the requested repo.

**`app/lib/adapters/code_host.dart`** — new `RepoNotFoundOrPrivate` exception type, platform-neutral (not GitHub-specific, since the same "can't tell not-found from private" ambiguity would apply to any host).

**`app/lib/adapters/github_adapter.dart`** — a 404 from GitHub's public API now throws `RepoNotFoundOrPrivate` specifically, instead of a generic `Exception`, so the caller can tell "try the private path next" apart from a real failure.

**`app/lib/review_page.dart`** — `load()` now tries the plain public fetch first (cheaper, no Edge Function round trip, and covers the vast majority of repos), and only falls back to `GitHubAppAdapter` on `RepoNotFoundOrPrivate`. If that fallback throws `GitHubAppNotInstalled`, shows a clear "install DiffState on this repo" prompt with a real link, instead of a generic error message.

## How it fits together

```
open a PR → GitHubAdapter (public, unauthenticated)
              │
              ├─ succeeds → render normally (unchanged from before)
              │
              └─ 404 (not found OR private) → GitHubAppAdapter
                                                 │
                                                 ├─ App installed → fetch via Edge Function → render normally
                                                 │
                                                 └─ App not installed → "install DiffState" prompt
```

Nothing about the review flow itself changed once files are fetched — same `splitDiffIntoChunks`, same `Section`s, same Supabase persistence as every other PR.

## Worth understanding, not obvious from a skim

- **GitHub's downloaded App private key needed a one-time format conversion** (PKCS#1 → PKCS#8, via `openssl pkcs8 -topk8 ...`) before it could be used — Deno's Web Crypto API (which the Edge Function uses to sign JWTs) only accepts PKCS#8, and GitHub hands out PKCS#1. This is a well-known mismatch with GitHub App keys generally, not specific to this setup. The converted key, not the original download, is what's stored as the `GITHUB_APP_PRIVATE_KEY` Supabase secret.
- **The Edge Function relies on Supabase's own "Verify JWT" setting** (on by default) to reject anyone not signed in to DiffState, rather than re-checking auth manually in the function's own code — one less thing to get wrong, and consistent with how Supabase expects this to be used.
- **No table tracks which repos have the App installed.** Rather than maintaining that state ourselves (which would need webhooks to stay in sync), the app just tries the public path first and asks GitHub directly whether the App is installed, every time, as a fallback. Slightly more requests for private-repo PRs, but no state to keep correct.
- **A 404 from GitHub's public API is genuinely ambiguous** — repo-doesn't-exist and repo-is-private-and-you-can't-see-it look identical, by GitHub's own design (so an unauthenticated caller can't even confirm a private repo exists). `RepoNotFoundOrPrivate` reflects that ambiguity honestly rather than pretending we know which one it is.

## What was actually tested

- `dart analyze` clean.
- Public repo path re-tested after these changes to confirm no regression (it doesn't touch the App path at all unless the public fetch 404s).
- Full private-repo flow tested for real: created the GitHub App, converted and set its key as a Supabase secret, deployed the Edge Function via the Supabase CLI, installed the App on an actual private repo, and opened a real PR from it through DiffState — loaded and reviewed successfully.
- **Not tested**: what the "install DiffState" prompt actually looks like/does for a repo where the App genuinely isn't installed (the manual testing so far went straight to "App installed, it works" — worth a quick check that the not-installed path renders correctly too).
