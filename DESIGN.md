# SapphireAI - Design Doc

Kept up to date as we build. This is the single source of truth for what/why/how — `PROGRESS.md` tracks day-to-day build status separately.

## Problem

AI coding agents generate code faster than humans can comfortably review it with traditional tooling. A normal GitHub diff doesn't preserve review progress across sessions, doesn't support structured section-level decisions, and doesn't scale well to fast-moving, AI-assisted changes. Reviews get fragmented across multiple sessions; reviewers lose track of what they already decided.

## Solution

A standalone review workspace — its own UI, not a GitHub-page overlay — where a reviewer opens a PR, marks each section of the diff LGTM / Needs changes / Deferred, and has those decisions persist across sessions. Smarter file navigation than flat alphabetical order. A quick-approve path for trivial changes to cut ceremony.

## Target user

Software engineers and tech leads reviewing PRs, especially (eventually) AI-assisted ones — though v0 doesn't yet build AI-context capture; that's a later phase.

## Product experience invariants

These are product requirements, not optional polish. A frontend change that
breaks one of them is incomplete even when its feature logic works.

1. **Navigation feels immediate.** Internal workspace navigation stays in the
   current browser runtime, preserves the application shell, supports browser
   Back/Forward, and never restarts authentication just to change views.
2. **Loading preserves context.** Prefer cached content, then cached content
   with a quiet refresh indicator, then a layout-matched skeleton. A blank
   canvas or full-page spinner is not an acceptable app-route loading state.
3. **Network work is deliberate.** Independent requests run concurrently,
   duplicate requests are coalesced, user-scoped data is cached only under the
   authenticated user id, and mutations update or invalidate affected caches.
4. **Heavy work is route-scoped.** Dependencies and data needed only by PR
   review must not delay the landing page, onboarding, queue, or profile.
5. **Layout remains stable.** Loading, empty, error, hover, and updated-data
   states keep control and panel dimensions stable and do not cause avoidable
   content shifts.
6. **Fast paths remain accessible.** Keyboard navigation, visible focus,
   reduced-motion preferences, readable status announcements, and responsive
   behavior are part of the same feature, not deferred cleanup.
7. **Performance regressions block merge.** Frontend PRs must complete the
   verification checklist in `frontend.md`, including internal links,
   Back/Forward, cached return navigation, slow-loading states, and console
   errors.

The detailed implementation contract and frontend definition of done live in
`frontend.md` under **Navigation and performance standards**.

## Features

### v0 — status

1. ✅ View a real PR's diff, fetched from GitHub, rendered on the page
2. ✅ Section-level review actions (LGTM / Needs changes / Deferred)
3. ✅ Persistence — decisions survive closing/reopening the page, and now sync across devices (Supabase, see step 7)
4. ✅ File navigation — jump-to-file links + per-file progress, in whatever order GitHub returns files (no custom sort). Real "similar files grouped together" ordering is deferred until phase 9's relationship analysis exists to inform it, rather than building a throwaway heuristic now
5. ✅ Quick-approve — one-click shortcut for trivial sections

**v0 is complete.**

### Later phases (sequenced, not yet built)

6. ✅ Browser extension — floating button on github.com PR pages, links out to the app (thin launcher only, no logic). App URL points to the Vercel production deployment at `https://sapphire-ai-review.vercel.app`
7. ✅ Real Supabase persistence + GitHub sign-in (zero scopes) — state syncs across devices. Per-reviewer by design (see Data model). Local storage deleted. See `docs/changes/0004-supabase-persistence.md`
9. ⛔ ~~AI-assisted filtering / within-diff relationship suggestions — scoped to relationships *within* one diff, not a whole-repo graph. **Decided: deterministic parsing (tree-sitter), not an LLM call** — deterministic, and cheap enough to run on every file in a PR without per-PR API cost or the disclosure/opt-in questions an LLM call over someone's code would raise (sharper once private repos are involved). Parses each changed file, labels a section by what kind of code it touches (function/class/variable), and links sections that plausibly relate to each other by name.~~ **Removed 2026-08-31**: the project moved to an LLM-first (Gemini) approach for code understanding instead — see `BACKEND.md`'s "Planned" section. `app/lib/tree_sitter/` and the code-kind filter/"may relate to" links built on it are deleted, along with the earlier deterministic-vs-LLM reasoning above (kept struck through as historical record, not current). See `docs/changes/0008-tree-sitter-code-classification.md` for what was originally built and why.
10. ✅ Private repo support — a GitHub App (separate from the sign-in OAuth App), installed per-repo, with a Supabase Edge Function holding its key. No code content is persisted anywhere — diffs are fetched live through the Edge Function and rendered in the browser; only section metadata (hashes, line numbers, status) goes to Supabase, same as the public-repo path. See `docs/changes/0007-private-repo-support.md`
11. ✅ **AI context capture** — the actual differentiator from an automated-review tool like CodeRabbit (see the "genuinely different category" discussion earlier): SapphireAI never judges code, it helps a human reviewer with context an AI coding agent has but a plain diff loses. Three sub-phases, all done: **11A** (frontend contract + review UI — provenance badges, filters, a context drawer — see `docs/changes/0010-agent-context-ui.md`), **11B** (a real capture tool, `capture/`, that reads a Claude Code session transcript and computes provenance/disagreement from an actual diff against the file's current content, not a guess — see `docs/changes/0011-agent-context-capture-cli.md`), and **11C** (durable, access-controlled storage — `ai_contexts` in Supabase, replacing an earlier git-committed sidecar file that had no access control at all, a real problem once a real captured prompt got pushed to this repo during testing — see `docs/changes/0012-agent-context-supabase-storage.md`). Claude Code only for now; other agents, "code nobody reviewed" detection, and real prompt-versioning-over-time (vs. today's simpler "revisited across N prompts" signal) remain open. The shape of it:
    - A tool that listens to AI coding-agent chat sessions (not just the final diff).
    - Identify which code blocks are unedited AI output vs. blocks the human went back and edited afterward — provenance, not just "AI wrote this PR." Unedited AI output is the least human-vetted code and should get review priority.
    - Version the user's prompts themselves over time, not just the resulting code.
    - Detect sections where no human review actually happened at all (a real gap, not just "unreviewed in SapphireAI" — could include work that shipped without ever being looked at).
    - Show the originating AI prompt as an overlay/annotation directly on the relevant code, so a reviewer doesn't have to go dig through a separate chat log to find why something was written this way.
    - Parse the AI conversation to detect disagreement moments — where the human rejected or corrected what the AI proposed and asked for something different — since that's a stronger signal than a block that was accepted as-is.
    - Present concise, agent-provided reasoning summaries and observable activity (prompts, plans, tool calls, decisions, edits, and checks), not private hidden chain-of-thought. Phase 11A surfaces this in a responsive context drawer and adds queue filters for agent changes, human edits, and disagreements. See `docs/changes/0010-agent-context-ui.md`.

### Explicitly out of scope for v0

- AI context capture (pulling suggestion/edit/reasoning out of a coding agent session — see phase 11)
- Multi-reviewer visibility — each reviewer's decisions stay private to them, decided deliberately
- Full-repo dependency graph / deep static analysis
- **GitLab — explicitly dropped, not deferred.** The `CodeHostAdapter` interface still supports adding it cleanly later if that ever changes, but it's not on the roadmap. Focus is GitHub only.

## Process

Feature work goes through a real branch + GitHub PR (not straight to `master`) — started with step 5. Doubles as realistic test data for the app itself, on top of the fixture PR (#1). Before asking to merge a feature PR, write a plain-language explainer to `docs/changes/NNNN-short-name.md` on that same branch (what changed, why, how it fits together, what was actually tested) — so review isn't blind. Docs/process files (this one, `PROGRESS.md`, `CLAUDE.md`) still commit directly to `master`.

Every PR that changes `app/` must also satisfy the frontend definition of done
in `frontend.md`. Reviewers should treat an unchecked performance, loading,
responsive, or navigation item as unfinished work rather than a follow-up.

## Architecture & tech stack

### Repository module boundaries

- `app/` is the frontend module. It owns browser rendering, review interaction, GitHub/Supabase client adapters, and frontend tests.
- `supabase/` is the backend module. It owns database migrations and deployed Edge Functions.
- `.diffstate/agent-context.json` is a versioned transport contract, not backend implementation. A capture tool can produce it and the frontend can consume it without coupling either module to the other's internals.
- Frontend and backend implementation changes should use separate branches and pull requests. A contract change can be described in both PRs, but schema/functions and UI work should not be mixed into one review unless they are impossible to deploy independently.

- **Frontend**: Dart + HTML/CSS (`package:web`, real DOM — not Flutter Web). Chosen for the user's existing fluency with this stack.
- **Backend**: Supabase (hosted Postgres + REST API + auth). No custom server we run ourselves. One Supabase Edge Function (`supabase/functions/github-app-pr-files/`) exists to hold the private-repo GitHub App's private key — the only server-side code in the whole project, and only because that key genuinely can't live in the browser. Access control otherwise via row-level security, not a trusted middle tier.
- **Browser extension**: separate codebase, vanilla JS/TS (Manifest V3 requires this — no Dart option). Thin launcher only: detect a PR page, inject one icon, build a link into the app.
- **Platform adapters**: `CodeHostAdapter` interface (`app/lib/adapters/code_host.dart`) — `GitHubAdapter` (public repos) and `GitHubAppAdapter` (private repos, via a GitHub App + Supabase Edge Function) are the two implementations. Nothing outside a specific adapter file is allowed to depend on GitHub's own details directly. Kept platform-neutral in shape even though GitLab itself is explicitly dropped (see out-of-scope section).
- **Diff parsing**: `app/lib/diff.dart` — platform-agnostic, works on any unified diff text regardless of which adapter fetched it, since unified diff is a plain git format, not a GitHub invention.
- **Auth**: "Sign in with GitHub" requesting zero scopes — proves identity only, grants no repo access. Public repos are read unauthenticated via GitHub's API (works fine, just at a lower rate limit — 60/hr vs. 5000/hr authenticated).
- **Persistence**: Supabase, per reviewer (`app/lib/persistence.dart`, `app/lib/auth.dart`). Syncs across devices — see `docs/changes/0004-supabase-persistence.md` for the full writeup.

## Data model

In-app shapes: `app/lib/models.dart` contains `ReviewStatus` (lgtm / needs_changes / deferred), `DiffChunk` (a parsed block of changed lines, pre-save), and `Section` (the saved, reviewable version). `app/lib/agent_context.dart` contains the phase 11A frontend contract for provenance, prompts, concise reasoning summaries, evidence, and observable activity.

Supabase schema (`supabase/migrations/0001_init.sql`):
- `pull_requests`: owner, repo, number, title, url
- `sections`: pull_request_id, file_path, stable id (hash of file path + normalized chunk text — same chunk gets the same id across reloads, but a later edit to that chunk gets a *new* id, so an edited section is treated as unreviewed rather than silently keeping a stale decision), start/end line, `is_simple`
- `review_states`: section_id, **reviewer_id**, status, updated_at — row-level security restricts each reviewer to their own rows (`auth.uid() = reviewer_id`). Per-user by design from the start.
- `ai_contexts` (phase 11, database schema not designed yet): will eventually hold captured provenance and reviewable agent context per section or file. The frontend shape exists in `app/lib/agent_context.dart`; real public PRs can currently transport the same data in `.diffstate/agent-context.json`, without a migration.

## Parked ideas / open questions

Not scoped or sequenced yet — recorded so they aren't lost, not committed to.

- **Dev mode vs. review mode** — whether/how a PR author's own interaction with the tool differs from a reviewer's (e.g. self-review before requesting review, responding to feedback). Undefined.
- **Assigned-PRs dashboard, fuller version** — the scoped-down v1 (one hardcoded repo, public only) is done, see `docs/changes/0009-assigned-prs-dashboard.md`. Still parked: multiple/configurable repos, and private-repo support (would need to go through the GitHub App path, same as file fetching does).
- **VS Code extension** — reviewing code (possibly pre-PR, local/uncommitted changes — ties into "dev mode") from inside the editor. Feasible without a full rewrite: VS Code extensions must be TypeScript/JS, but could embed the already-compiled Dart app in a webview panel. Would need: a real extension shell, a local-git-diff data source instead of (or alongside) the GitHub adapter, a VS Code-storage persistence adapter instead of `localStorage`, and would actually simplify auth (VS Code has built-in GitHub sign-in). Separate track, not started.
