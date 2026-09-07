# 0039 — Pull request comments (post, reply, resolve)

## What changed

The Discussion tab's "Conversation threads" placeholder is now real. Reviewers can:

- **Read** every general PR comment and every inline (per-line) comment, grouped into threads with their replies, matching what GitHub itself shows.
- **Post** a new general comment (from the Discussion tab) or a new inline comment on a specific diff line (select the line, click "Comment" in the selection toolbar — the same toolbar Explain/Show usage/Dry run already use).
- **Reply** into an existing inline thread.
- **Resolve or reopen** an inline thread.

Inline threads render right next to their diff line, not tucked away in the Discussion tab — the diff view breaks around them the same way GitHub's own does. General PR comments (not tied to any file) stay in the Discussion tab's flat list.

Reviewer (re)assignment, asked for in the same request this came from, turned out to already be built (PR #42's reviewer picker) — nothing needed there. Private per-reviewer notes, the third part of that request, is a separate, not-yet-started feature.

## Why a new Edge Function, and why GraphQL for one small piece

`github-pr-control` already has an established, working pattern for this kind of thing — read via the GitHub App's installation token when possible, write always as the signed-in human's own GitHub OAuth token, so GitHub attributes every write to the actual person, never to the SapphireAI App. Comments are a big enough, distinct enough concern (their own read/write shapes, their own thread-grouping logic) that they got their own function, `github-pr-comments`, rather than growing `github-pr-control` further — but they reuse that exact same auth convention line-for-line.

One real wrinkle: GitHub's REST API has no idea whether a thread is resolved — that's only exposed through GitHub's GraphQL API. Every other GitHub call in this codebase is REST-only. Asked directly whether to defer resolution state or build it now via GraphQL; the answer was to build it now. So `github-pr-comments` is REST for everything except resolution: one GraphQL query correlates each REST-fetched thread with its resolved/unresolved state and the GraphQL thread id GitHub's `resolveReviewThread`/`unresolveReviewThread` mutations require, and those two mutations are the only other GraphQL calls in the function.

## How it fits together

- **`supabase/functions/github-pr-comments/index.ts`** — the new Edge Function.
  - `list`: fetches GitHub's issue comments (general) and review comments (inline) in parallel, groups review comments into threads by their `in_reply_to_id`, and correlates resolution state from one paginated GraphQL query (`reviewThreads { isResolved resolvedBy comments(first: 1) { databaseId } }`) keyed by each thread's opening comment id.
  - `create`: posts a general comment (`POST .../issues/{number}/comments`) or an inline comment (`POST .../pulls/{number}/comments`, needs the head commit SHA) depending on whether a file path was given.
  - `reply`: posts to GitHub's dedicated reply endpoint (`POST .../pulls/{number}/comments/{id}/replies`) — general comments have no reply concept on GitHub's side, so this only ever targets an inline thread.
  - `resolve_thread` / `unresolve_thread`: the two GraphQL mutations, always using the viewer's own token.
- **`app/lib/pr_comments_contract.dart`** — parses the function's response into `PullRequestCommentThread`/`PullRequestCommentReply`. A thread exposes `replyTargetCommentId` (the numeric id a reply needs) and `canToggleResolved` (true only for an inline thread GitHub has actually assigned a GraphQL thread id to).
- **`app/lib/pr_comments_client.dart`** — `PullRequestCommentsClient`, structured identically to `github_pr_control.dart`'s client (same token handling, same `FunctionException` → typed-exception mapping).
- **`app/lib/review_page.dart`**:
  - `_renderDiffLines` now takes the file path and, per line, calls `_renderInlineCommentsForLine` — which renders any real threads on that line plus an open compose box, splitting the diff's colored line-groups around it.
  - The selection toolbar gained a fourth button, "Comment" (`_SelectionAction.comment`), handled separately from Explain/Show usage/Dry run in `_actOnSelection`: those three open a panel keyed by the selected *range*, rendered at the end of the file; a comment instead opens a compose box keyed by file+*line*, rendered inline right at that line.
  - `_renderDiscussionContent`/`_renderCommentsSection` render general comments and an "Add a comment" compose box; inline comments are deliberately not duplicated there, just summarized as a count.
  - All comment state (`_commentThreads`, compose/reply/resolve in-flight sets) is loaded once via `_loadCommentThreads()` (alongside the existing `_loadPullRequestControl()` call) and reloaded after every write, rather than hand-patching the in-memory list — keeps it from ever drifting out of sync with GitHub.

## What was tested

- `deno fmt` / `deno lint` / `deno check` on `github-pr-comments/index.ts`: all clean.
- `dart analyze` and `dart format` on the whole `app/` package: no issues.
- `dart test`: all 110 tests pass, including a new `pr_comments_contract_test.dart` (parses a general comment and an inline thread with a reply; a resolved thread with no GraphQL thread id can't be toggled; rejects a malformed response).
- `dart pub global run webdev build`: a real production build succeeds with no compile errors.
- **Not yet tested against a real GitHub PR** — no live end-to-end pass (posting a real comment, replying, resolving) has been run yet, unlike several earlier features in this project that were driven live before merging.

## What's not done / known gaps

- **Not driven live yet.** The next real test of this feature should be against an actual open PR: post a general comment, post an inline comment, reply, resolve, reopen, and confirm each shows up correctly both here and on github.com.
- **Single-line inline comments only** — GitHub also supports multi-line comment ranges (`start_line`/`start_side`); this only ever anchors to one line (the end of whatever was selected when "Comment" was clicked).
- **No comment editing or deletion** — only posting new comments/replies and resolving/reopening threads.
- **Private per-reviewer notes** — the other half of the request this came from, not started yet.
