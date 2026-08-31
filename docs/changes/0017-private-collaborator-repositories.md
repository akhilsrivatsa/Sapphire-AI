# Private collaborator repositories

## Problem

The workspace originally authorized GitHub App installations only when their
owner matched the signed-in user or one of the user's member organizations.
That excluded private repositories owned by another personal account even when
the viewer was a collaborator and the App was installed on the repository.

## Authorization

`github-app-workspace` now treats outside-owner installations as candidates,
not as authorized data. For each installed repository it calls GitHub's
collaborator-permission endpoint with that installation's short-lived token and
the verified viewer login. The repository is returned only for a readable role.

- The viewer's GitHub numeric id must still match the Supabase identity.
- Rejected installation and repository names are never returned to the browser.
- Private contents and pull requests still use installation tokens only.
- The OAuth App still requests `read:org`, not the broad `repo` scope.
- The repository owner still controls whether the App is installed and which
  repositories that installation can access.

The current scan is appropriate for the App's small installation count. Move
to GitHub App user access tokens and `/user/installations` before installation
volume makes cross-installation permission checks operationally expensive.
