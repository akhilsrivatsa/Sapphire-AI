# CLAUDE.md

## Working agreement (read this first)

- **Don't scaffold, install, or write code until the plan, tech stack, and feature scope have been explicitly confirmed in conversation.** A plan-mode approval signal is not sufficient on its own — check in with plain-language confirmation before generating files.
- Decide things together: lay out options, ask, wait for an actual answer in the chat, then act. Don't fill in unstated preferences (frameworks, hosting, libraries) unilaterally and treat silence as agreement.
- Keep steps small and check in before big scaffolding jumps, not just at the very start.
- When a decision is made, record it below so it doesn't need to be re-litigated later — but don't add speculative sections for decisions that haven't actually been made yet.

## Project

DiffState — a structured review workspace for AI-assisted PRs, layered on top of GitHub (see the product spec doc for full MVP definition: problem, target user, in/out of scope, metrics).

## Status

See `PROGRESS.md` for what's built vs. in-flight. Repo: https://github.com/akhilsrivatsa/diffstate (private).

## Process

- Commit modularly — one logical change per commit, not everything at once.

## Decisions made (v0)

- Form factor: standalone web app (own UI), not a GitHub page overlay. A small vanilla-JS browser extension only injects a launch icon next to PRs and links out to the app.
- Frontend: Dart + HTML/CSS (`package:web`, not Flutter Web) — the user's preferred/most comfortable stack.
- Backend: Supabase (hosted Postgres + REST API + auth) once set up, no custom server. Dart talks to Supabase directly; access control via RLS, not a trusted middle tier. **Deferred for now**: no Supabase project exists yet — review state currently goes to browser local storage instead, swapped for Supabase (and sign-in along with it) once cross-device sync actually matters.
- Auth: "Sign in with GitHub" requesting zero scopes (identity only, no repo access) — public repos are read unauthenticated via GitHub's API. Private-repo support is deferred and would need a GitHub App + a small Edge Function later, not a general backend.
- v0 scope: section-level review actions (LGTM/Needs changes/Deferred), multi-session memory, basic file nav, quick-approve for trivial hunks — GitHub only. AI context capture and GitLab support are explicitly deferred to later phases.
