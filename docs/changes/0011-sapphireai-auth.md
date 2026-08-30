# SapphireAI rebrand, authentication, and live private PR queue

## Why

The production sign-in button reached GitHub, but the page appeared to crash
after the callback. The OAuth exchange was working; the dashboard then tried to
load a private default repository through an Edge Function that had never been
deployed and rendered the raw network exception as the entire page.

This change also establishes SapphireAI as the product identity and turns the
existing Supabase authentication into a complete account flow with an
app-facing profile record.

## What changed

- Replaced visible DiffState branding with SapphireAI, including a faceted
  sapphire mark, favicon, browser extension copy, metadata, and documentation.
- Added pending and recoverable error states to GitHub sign-in. The same OAuth
  flow signs in existing users and creates first-time accounts.
- Added `public.profiles` with owner-only RLS. Credentials remain in Supabase
  Auth; the frontend synchronizes GitHub display metadata into the profile row.
- Added and deployed `github-app-pull-requests`, which returns the real open PR
  queue for repositories available to the existing GitHub App.
- Changed the unauthenticated default queue to the real public `dart-lang/http`
  repository. Private repositories still use the GitHub App path.
- Converted missing/unreachable private feed behavior into an explicit backend
  connection state instead of a raw exception page.
- Corrected the Supabase production Site URL while retaining the existing
  Vercel redirect allowlist.
- Replaced the legacy DiffState GitHub OAuth App credentials in Supabase with
  the dedicated SapphireAI OAuth App. The client secret remains external to
  the repository.

## Data and privacy boundaries

- Supabase Auth remains the credential and session store.
- `profiles` contains only user id, GitHub login, display name, avatar URL, and
  timestamps. RLS limits every operation to the current user.
- GitHub installation tokens stay inside Edge Functions and are never returned
  to the browser.
- Agent context continues to expose concise summaries and observable events,
  never hidden chain-of-thought.

## Verification

- `dart analyze`
- `dart test` - 37 tests passed
- `dart pub global run webdev build --release`
- Desktop and 390 px browser QA of the sign-in screen
- Live GitHub OAuth callback in an authenticated browser
- GitHub authorization screen verified as `Authorize SapphireAI`
- Clean callback URI tests for the root and a specific PR route
- Live private queue verification against `akhilsrivatsa/diffstate`, returning
  the actual open PRs #13 and #1 through the deployed GitHub App function
- Production deployment `dpl_FXHyfWBovkrocomGBRfFhnRGoSSt` is ready and
  aliased to `https://diffstate.vercel.app`
- Supabase security advisors: no table/RLS findings; the project reports only
  the existing leaked-password-protection warning, which does not affect the
  GitHub-only OAuth flow
