# Shared GitHub repositories

## Summary

Authenticated workspaces now include public repositories the signed-in GitHub
user owns, collaborates on, or can access through organization membership. The
workspace merges those repositories with SapphireAI GitHub App installations,
so a public repository shared from another personal account can appear without
being mistaken for an unavailable account.

## Access model

- GitHub OAuth remains limited to `read:org`; SapphireAI does not request the
  broad `repo` scope.
- `/user/repos` is requested with `visibility=public` and the `owner`,
  `collaborator`, and `organization_member` affiliations.
- Public results are checked again for `private: false` before use.
- GitHub App installation repositories are deduplicated ahead of OAuth public
  repositories and remain the only source of private repository data.
- Provider and installation tokens remain server-side and are never persisted.

A private repository shared by an outside personal or organization account is
included only when its owner has installed the App and GitHub's collaborator
permission endpoint confirms the viewer can read that repository. A future
GitHub App user-access-token flow should replace the cross-installation scan as
the customer count grows.

## User experience

Accounts with public repository access but no App installation stay selectable
in onboarding and the review queue. `accessKind: shared` distinguishes outside
owners from personal and member-organization accounts, so the UI explains that
the repository owner controls private access instead of offering an action the
viewer cannot complete.

## Deployment

This change updates both independently deployed surfaces:

```sh
npx --yes supabase functions deploy github-app-workspace \
  --project-ref vtndflbwyjhpxdmuxzlb --use-api
./scripts/deploy-vercel-production.sh
```
