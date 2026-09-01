# Request pull request reviewers

## Summary

SapphireAI authors and repository maintainers can now request reviews directly
from the pull request control panel. The picker searches the live set of GitHub
collaborators who can access the repository, supports multi-select, identifies
pending requests and prior review decisions, and sends notifications through
the signed-in user's GitHub identity.

## Backend contract

`github-pr-control` now exposes:

- `viewer.canRequestReview`
- `assignableReviewers[]` with `login` and `avatarUrl`
- the existing `requestedReviewers[]` pending-request list
- `request_reviewers`, which accepts `reviewerLogins[]` and
  `expectedHeadSha`

The action requires repository write access, revalidates candidates against
GitHub immediately before submission, excludes the pull request author and the
requester, rejects duplicate pending requests, and returns a fresh snapshot.

## Verification

Run the Dart and Deno test suites, build the release bundle, deploy the updated
`github-pr-control` Edge Function, and verify the searchable picker on desktop
and mobile against a real pull request where the viewer has write access.
