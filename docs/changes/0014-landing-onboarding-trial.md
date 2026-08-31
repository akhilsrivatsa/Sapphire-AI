# 0014 - Public landing, GitHub onboarding, and trial access

## Product flow

The root route now has two deliberate states:

1. Signed out: a public SapphireAI landing page with an interactive review
   preview and GitHub OAuth CTA.
2. Signed in: a repository onboarding workspace backed by the live
   `github-app-workspace` response.

The onboarding view groups authorized personal and organization installations,
supports repository search, shows live open-PR counts, and opens the selected
repository's review queue. It does not contain fixture repositories or pull
requests.

## Authentication fix

Auth initialization now happens once before routing, so a PKCE callback to the
root route exchanges its code before the landing/onboarding decision. GitHub's
provider token is retained separately when Supabase refreshes the access token;
this prevents a valid SapphireAI session from losing workspace sync and asking
the user to reconnect unexpectedly.

OAuth requests `read:org` for membership verification. Repository contents
continue to flow only through explicit GitHub App installations.

## Trial model

Migration `20260831014801_add_trial_entitlements.sql` adds an owner-scoped plan,
14-day trial window, and selected repository preference to `public.profiles`.
Onboarding, dashboard, and real review routes enforce the entitlement. The
selected repository never grants access; GitHub authorization is re-evaluated
on each workspace sync.

## Verification

- `dart analyze`
- `dart test`
- Supabase migration applied to `vtndflbwyjhpxdmuxzlb`
- Profile RLS, trial columns, and constraints inspected after migration
- Desktop/mobile browser QA and hosted OAuth click-through are required before
  merge
