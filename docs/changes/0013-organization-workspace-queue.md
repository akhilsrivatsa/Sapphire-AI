# Organization workspace queue

## Summary

SapphireAI now builds the review queue from the signed-in user's live GitHub
App installations. Reviewers can switch between one repository, one personal
or organization account, and every accessible installation. The existing
`Needs your review` and `Submitted by you` filters work across all selected
repositories.

## Frontend

- Added `GitHubWorkspaceClient` and a strict browser-neutral response parser.
- Added repository, owner, and all-accessible URL scopes.
- Added live account and repository selectors, installation state, and a
  GitHub App access-management link.
- Added repository identity to aggregate PR rows and review links.
- Preserved the originating queue scope when opening a PR and using Back to
  queue.
- Kept public repository loading as the explicit single-repository fallback.

## Backend

- Added and deployed `github-app-workspace` in Supabase project
  `vtndflbwyjhpxdmuxzlb`.
- The function validates the Supabase session, verifies the GitHub viewer and
  their organizations with the OAuth provider token, then intersects those
  owners with GitHub App installations.
- The GitHub numeric identity must match the GitHub identity attached to the
  Supabase Auth session; the function rejects substituted provider tokens.
- OAuth requests `read:org` but not `repo`. Repository contents remain behind
  short-lived installation tokens.
- Personal installations are visible only to the matching GitHub login;
  organization installations require verified organization membership.
- Provider and installation tokens are never returned to the browser.

## Routing

- Repository: `?owner=OWNER&repo=REPO`
- Account or organization: `?owner=OWNER&repo=REPO&scope=owner&workspace_owner=ACCOUNT`
- All accessible: `?owner=OWNER&repo=REPO&scope=all`
- Review links use `return_scope` and `return_owner` only to restore the queue;
  those parameters do not change the PR repository being reviewed.

## Deployment

Edge Function changes are independent of the Vercel frontend deployment:

```sh
npx --yes supabase functions deploy github-app-workspace \
  --project-ref vtndflbwyjhpxdmuxzlb --use-api
./scripts/deploy-vercel-production.sh
```

The GitHub OAuth application must keep the production and local callback URLs
in the Supabase redirect allowlist. Existing users may see GitHub's additional
permission screen once when `read:org` is first requested.
