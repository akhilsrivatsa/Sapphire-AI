# Synchronize review status across queue and PR controls

## Problem

The dashboard inferred review state only from GitHub's current reviewer
assignments. GitHub normally clears an assignment after a review is submitted,
so an approved pull request appeared as `Awaiting reviewer` in the queue even
though the PR detail showed the approval. The detail action panel also offered
the same approval action again.

## Decision

- Pull request feeds now include the latest effective review per GitHub user in
  addition to pending reviewer assignments.
- Queue badges and metadata prioritize change requests and approvals before the
  unassigned state.
- The signed-in viewer's completed review is shown as the current decision. The
  UI offers only the opposite decision unless GitHub explicitly requests a new
  review.
- Successful PR mutations update the cached workspace summary immediately and
  then invalidate it for background revalidation.
- A failed review-history fetch is represented as `reviewSyncComplete: false`;
  it is never interpreted as no review activity.

## Backend contract

Both `github-app-workspace` and `github-app-pull-requests` return:

```json
{
  "requestedReviewerLogins": [],
  "reviews": [{"login": "reviewer", "state": "approved"}],
  "reviewSyncComplete": true
}
```

Review states are normalized to `approved`, `changes_requested`, `commented`,
or `dismissed`. The response remains backward-compatible with the previous
frontend because the new fields are additive.

## Verification

- `dart analyze`
- `dart test`
- `dart pub global run webdev build --release`
- `deno check` for both changed Edge Functions
- shared Deno review/workspace tests
- local browser verification against the real public PR #1 on desktop and
  390px mobile: the queue renders one approval, Back-to-queue remains an SPA
  transition, and no console errors or horizontal page overflow occur
