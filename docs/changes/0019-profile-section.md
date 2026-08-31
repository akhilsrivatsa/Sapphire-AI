# Authenticated SapphireAI profile workspace

## Why

SapphireAI already created owner-scoped profile rows, but users had no place to
view or manage that account. Identity and sign-out controls were scattered
across onboarding, review queues, and PR reviews.

## What changed

- Added a dedicated authenticated profile view at `?view=profile`.
- Added profile entry points to onboarding, the queue sidebar/account area, and
  individual PR review account controls.
- Added editable display name, role, company, and default review focus.
- Added plan/trial status, GitHub identity, email, repository access management,
  membership date, and sign-out controls.
- Preserved the originating repository and workspace scope while moving into
  and out of the profile.
- Updated GitHub profile synchronization so provider-owned username/avatar data
  refreshes without overwriting a user-customized display name.

## Data boundary

The existing `public.profiles` table remains protected by owner-only select,
insert, and update policies using `auth.uid() = profiles.id`. The additive
migration adds `role_title`, `company`, and constrained `review_focus` fields.
These values personalize the UI only and never authorize repository access.

## Verification

- Profile contract and navigation route unit tests
- Dart analysis and complete test suite
- Supabase migration history and schema verification
- Supabase security and performance advisor review
- Release build plus authenticated desktop and mobile browser QA
