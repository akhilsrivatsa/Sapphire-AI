# 0015 - Distinct SapphireAI public experience

## Product direction

The public page now uses a SapphireAI-specific acquisition experience rather
than the common centered-headline-and-browser-mockup layout. The first viewport
is an asymmetric review-intelligence canvas built around the product's four
signals: change map, context trace, evidence, and reviewer state.

The product preview is interactive. Reviewers can switch between intent,
activity, and evidence, and can inspect three changed files without leaving the
landing page. The preview remains illustrative and never substitutes for live
GitHub data after authentication.

## Content standards

- Position SapphireAI as review intelligence for agentic software teams.
- Describe observable activity and concise reasoning summaries without claiming
  access to private hidden chain-of-thought.
- Avoid fabricated customers, testimonials, adoption metrics, or risk scores.
- Keep GitHub as the source of truth and distinguish identity from repository
  authorization in both marketing and onboarding copy.
- Treat inspiration as funnel research, not a visual or textual template.

## Scope

This is a frontend-only change. GitHub OAuth, Supabase profile provisioning,
trial enforcement, workspace synchronization, and repository selection retain
their existing contracts.

## Verification

- Dart formatting, analysis, unit tests, and release web build.
- Desktop and 390 px browser QA.
- Landing preview tabs and changed-file controls.
- GitHub CTA navigation and OAuth return route.
