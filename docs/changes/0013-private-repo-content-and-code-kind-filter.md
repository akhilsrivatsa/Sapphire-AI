# Private-repo file content, PR listing for any repo, and a code-kind filter

## What problem this solves

Two real, previously-documented backend gaps were finally closed, plus a small frontend feature to make one of them visible:

1. **Tree-sitter classification and agent-context manifest validation silently did nothing on private repos.** `github-app-pr-files` only ever returned diff patches, never full file content — a known, already-documented limitation that stayed low-stakes right up until this repo itself went private, at which point it stopped affecting "occasional private repos" and started affecting *every* PR here.
2. **The dashboard couldn't list PRs for private repos at all.** The frontend (`github_app_pull_request_feed.dart`, PR #11) had already been calling a `github-app-pull-requests` function that didn't exist yet, showing an "install SapphireAI" prompt in the meantime.
3. Together, these were the last missing pieces for "sign in and use SapphireAI on any repo" — via self-serve GitHub App install, the access model explicitly chosen over broadening the OAuth sign-in scope (see conversation: the zero-scope sign-in decision was deliberate from early in this project, and broadening it wasn't going to happen without a real reason).

## What changed

**`supabase/functions/_shared/github_app.ts`** (new, or rather *recreated* — see below) — the App JWT / installation-token handshake, shared by every function that acts through the GitHub App.

**`supabase/functions/github-app-pr-files/index.ts`** — now fetches and returns each changed file's real content (`rawContent`) alongside the diff patch, using GitHub's contents API (`?ref=<head sha>`, `Accept: application/vnd.github.raw+json`) through the installation token. Fetched concurrently across all changed files. A file's content fetch failing (binary, too large, etc.) just leaves `rawContent: null` for that one file rather than failing the whole request. Refactored to use `_shared/github_app.ts` instead of its own inline copy of the JWT handshake.

**`supabase/functions/github-app-pull-requests/index.ts`** (new) — lists every open PR in one repo through the App, matching the exact contract the frontend was already calling (`{owner, repo}` → `{pullRequests: [...]}`, `not_installed`/`installUrl` on 404).

**`app/lib/adapters/code_host.dart`** — `ChangedFile` gained `rawContent` (already-fetched inline text) alongside the existing `rawContentUrl` (a URL to fetch). New `resolveRawContent(file)` is the one place any caller now goes to get a file's content regardless of which path (public URL vs. private inline) provided it.

**`app/lib/adapters/github_app_adapter.dart`** — populates `rawContent` from the Edge Function's response.

**`app/lib/tree_sitter/pr_analysis.dart`, `app/lib/agent_context_manifest.dart`** — both switched from checking `file.rawContentUrl` directly to calling `resolveRawContent(file)`, so both now work on private repos without any public/private branching of their own.

**`app/lib/review_page.dart`** — a second, independent filter row (All kinds / Functions / Classes / Variables), combining with the existing agent-context filter rather than replacing it. The data (`section.codeKind`) already existed from phase 9; there was just no way to filter by it, only see it as an inline badge.

## How it fits together

```
Private repo, GitHub App installed:
  github-app-pull-requests → dashboard lists real open PRs (was: "install SapphireAI" forever)
                                │
                                pick a PR
                                │
  github-app-pr-files → files with real rawContent, not just diffText
                                │
                                ├─ tree-sitter classification now runs → codeKind badges appear
                                │    → the new filter row has something to filter
                                │
                                └─ agent-context manifest validation now works for modified files too
```

## Worth understanding, not obvious from a skim

- **`_shared/github_app.ts` isn't actually new — it existed once already**, on `feat/merge-from-diffstate`, a branch built earlier for the "merge a PR from inside SapphireAI" feature that never got merged to `master`. When `github-app-pull-requests` tried to import it, the deploy failed with a missing-file error, because that branch's work was never on `master` at all. Rather than duplicate the JWT handshake a third time (it would've been the third copy: the original inline one, the merge-from-diffstate one, this one), it was recreated properly here and `github-app-pr-files` was refactored to use it too — so there's exactly one copy again, not a growing pile of near-identical ones.
- **This is what actually made the private-repo classification gap visible in the first place.** It went unnoticed for a while because it only affected "someone else's private repo" — a low-visibility failure mode. It became impossible to miss only once this repo itself switched to private and every PR stopped showing classification badges at all.
- **The access-model decision this unblocks was made explicitly, not assumed**: self-serve GitHub App install (existing per-repo, revocable, explicit) over broadening the OAuth sign-in scope (would've reversed an earlier deliberate zero-scope decision). Both `github-app-pull-requests` and the private-repo file-content fetch are exactly the pieces that decision needed — nothing here required touching sign-in at all.
- **Concurrent content fetching, not sequential** — a PR with many changed files would otherwise mean one GitHub API round trip per file, in sequence, which adds up. All content fetches for one PR happen in parallel via `Promise.all`.

## What was actually tested

- `dart analyze` clean, `dart test`: 33/33 passing.
- **Both Edge Functions deployed and smoke-tested directly** (via curl with the service role key, bypassing the need for a full browser OAuth session): `github-app-pr-files` against this repo's own PR #12 — confirmed all 18 changed files came back with real, correctly-sized `rawContent` (e.g. 44KB for `review_page.dart`, matching its real size). `github-app-pull-requests` against this repo — confirmed it correctly lists the one currently-open PR (#1) with real author/reviewer data.
- **Not yet tested**: the code-kind filter and classification badges in an actual signed-in browser session against a private repo (this repo). The Edge Function fixes were verified to return correct data; whether the frontend correctly turns that into visible badges and a working filter, live, hasn't been checked yet in this PR.
