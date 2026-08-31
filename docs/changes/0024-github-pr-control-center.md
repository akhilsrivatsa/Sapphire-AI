# GitHub pull request control center

## Problem

SapphireAI showed diffs and private review state but required reviewers to
return to GitHub for checks, approvals, change requests, branch updates, stack
context, and merging. The previous App-owned merge concept also attributed the
write to an integration instead of the reviewing human.

## Implementation

- Added the `github-pr-control` Supabase Edge Function.
- Read-side GitHub state uses the repository's installation token when one is
  available. Write actions always use the verified reviewer's OAuth token.
- The function normalizes check runs and legacy statuses, reads current review
  decisions and branch protection, and derives open PR stacks from base/head
  branch relationships.
- Every mutation includes the expected head SHA. Downstack PRs and GitHub merge
  gates block merge; SapphireAI does not bypass GitHub protections.
- Added a typed Dart contract and a 15-second, user-keyed snapshot cache.
- Added a responsive merge center beside the diff with live checks, review
  state, stack navigation, approval/change-request actions, update branch, and
  an explicit merge confirmation.
- The control panel loads in parallel and replaces only its own DOM content, so
  it does not delay changed files, rebuild the diff, or reset scroll position.
- Gemini structural classification now runs after the first diff render and
  preserves scroll when its labels arrive; a slow model response can no longer
  hold the hosted PR route on "Loading changed files."

## Authentication change

GitHub OAuth now requests `read:org repo`. Repository reads still prefer the
scoped GitHub App. The `repo` scope exists so GitHub can attribute approval and
merge actions to the human reviewer. Existing sessions require one reconnect.

## Verification

- Deno formatting, lint, type checking, and unit tests for gate normalization,
  effective review state, and stack derivation.
- Dart analysis, unit tests, and release web build.
- Desktop and mobile browser QA against a real PR route.
