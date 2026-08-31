# SapphireAI deployment

SapphireAI uses two Vercel projects so unmerged work can never replace the
production application.

| Lane | Vercel project | Trigger | Result |
| --- | --- | --- | --- |
| Production | `sapphire-ai` | Every push to `master`, including every merged PR | Fresh production deployment and `sapphire-ai-review.vercel.app` update |
| Preview | `sapphire-ai-preview` | PR open/update/reopen, or manual workflow dispatch | Isolated deployment URL posted on the PR |

The Supabase Edge Functions are deployed separately. A Vercel deployment does
not deploy files under `supabase/functions/`.

## Automation

`.github/workflows/deploy.yml` runs for every push to `master`. It checks out
the exact merged commit, runs analysis and tests, creates a Dart release build,
and deploys it to the production Vercel project.

`.github/workflows/preview.yml` runs for every same-repository pull request into
`master`. It performs the same checks, deploys to the dedicated preview Vercel
project, and creates or updates one preview-link comment on the PR. Forked PRs
do not receive deployment secrets and are intentionally skipped.

Both workflows use concurrency controls:

- Production deployments run sequentially so an older merge cannot cancel a
  newer production release halfway through.
- A new commit on one PR cancels that PR's obsolete preview deployment.

## Required GitHub secret

The repository must define one Actions secret:

- `VERCEL_TOKEN`: a Vercel access token scoped to
  `bharath-raghunaths-projects`, with access to both Vercel projects.

The Vercel organization and project IDs are identifiers, not credentials. They
are kept as defaults in the wrapper scripts and can be overridden with
`VERCEL_ORG_ID` and `VERCEL_PROJECT_ID`.

Never commit a Vercel token or place it in a workflow file. Rotate the GitHub
secret whenever the token is rotated in Vercel.

## Local preview deployment

Prerequisites:

- Dart `3.13.1` or compatible with `app/pubspec.yaml`.
- Node.js 20 or newer.
- An authenticated Vercel CLI account with access to `sapphire-ai-preview`, or
  `VERCEL_TOKEN` exported in the shell.

From the repository root:

```sh
./scripts/deploy-vercel-preview.sh
```

The command builds the current checkout and returns a unique URL in the
dedicated preview project. It never changes `sapphire-ai-review.vercel.app`.

Maintainers can reproduce a production deployment with:

```sh
./scripts/deploy-vercel-production.sh
```

Do not use the production script to test unmerged work.

## How deployment works

`scripts/prepare-vercel-output.sh` produces Vercel Build Output API artifacts
under the ignored `.vercel/output` directory. `scripts/deploy-vercel.sh` copies
only that prebuilt output and a generated project-link file to a temporary
directory before upload.

This metadata-free upload is intentional. The GitHub repository is private and
has multiple collaborators; uploading the Git checkout directly can trigger
Vercel Hobby's private-repository author restriction. The generated artifact
contains no Git credentials, Vercel token, Supabase secrets, or source history.

## OAuth redirect URLs

GitHub sign-in through Supabase must be allowed to return to both production
and preview hosts. Supabase project `vtndflbwyjhpxdmuxzlb` should include:

```text
https://sapphire-ai-review.vercel.app/**
https://sapphire-ai-preview.vercel.app/**
https://sapphire-ai-preview-*-bharath-raghunaths-projects.vercel.app/**
```

Set `https://sapphire-ai-review.vercel.app` as the Supabase Site URL. The old
`https://diffstate.vercel.app` host is retained only as a permanent redirect
for existing links; do not use it as a new callback or public application URL.

If the Vercel project or team slug changes, update the Supabase Authentication
URL allowlist before relying on the new deployment URLs.

## Failure handling

1. Open the failed GitHub Actions run and identify whether verification, build,
   or deployment failed.
2. Run the corresponding local script from the same commit.
3. Use `vercel inspect DEPLOYMENT_URL` for deployment metadata.
4. Fix the source or configuration and push a new commit. Do not bypass tests
   by manually promoting a failed artifact.
5. If production is unhealthy, use `vercel rollback` from an authenticated
   maintainer account, then fix forward on `master`.
