# SapphireAI production domain

## Why

The production Vercel project and URL still exposed the former DiffState name
after the product rebrand. That made the public deployment and OAuth callback
configuration inconsistent with the SapphireAI interface.

## What changed

- Renamed the existing production Vercel project from `diffstate` to
  `sapphire-ai` without changing its project or organization IDs.
- Made `https://sapphire-ai-review.vercel.app` the canonical production URL.
- Configured `https://diffstate.vercel.app` as a permanent redirect so existing
  links preserve their path and query parameters.
- Updated the Supabase Site URL and redirect allowlist for the canonical host.
- Kept `sapphire-ai-preview` as the isolated project for pull request previews.
- Updated deployment documentation and auth redirect test fixtures.

The globally shared `sapphire-ai.vercel.app` and `sapphireai.vercel.app`
aliases were unavailable. A future custom domain can replace the canonical
Vercel hostname without another project migration.

## Verification

- Dart analysis and tests
- Release web build
- Canonical production host returns the SapphireAI application
- Legacy host returns a permanent redirect and preserves route parameters
- Supabase URL Configuration contains the canonical Site URL and callback
