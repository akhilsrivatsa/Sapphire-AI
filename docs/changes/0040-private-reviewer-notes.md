# 0040 — Private per-reviewer notes

## What changed

Each block (a section) now has a "Note" toggle next to Explain/Agent context. Clicking it opens a small textarea, private to whoever wrote it — not the PR author, not any other reviewer, nobody but that one signed-in person. Saving persists it; reopening the PR later (this session or a completely different one) brings it back. The button itself shows a small dot when a note already exists on that block, so a reviewer can spot which ones they've annotated without opening each one.

This was the second of two asks bundled with comments (`docs/changes/0039`) and reviewer assignment (already built, PR #42). `BACKEND.md`'s Phase B had this explicitly flagged as "needs a decision: fully ephemeral or persisted-but-private" — the user's own phrasing when asking for it ("save devs previous work from the last time. even notes and stuff") settled that toward persisted.

## Why it mirrors `review_states`, not `ai_contexts`

This codebase already has two different privacy patterns for PR-scoped data:

- **`ai_contexts`**: shared and writable by any authenticated user, because it describes the PR itself (what an agent did), not one reviewer's private opinion.
- **`review_states`**: strictly private to the reviewer who wrote it — a decision only means something as *that person's* judgment.

A private note is obviously the second kind, so `reviewer_notes` copies `review_states`' exact shape: one row per `(section_id, reviewer_id)`, RLS scoped to `auth.uid() = reviewer_id` for every operation. The only difference is a delete policy — a review decision always has a value and is never "cleared," but a note naturally can be, so saving an emptied note deletes the row instead of leaving a blank one behind.

No new Edge Function was needed. Unlike comments (which have to talk to GitHub), a private note is purely SapphireAI's own data — plain Supabase reads/writes via the client SDK, same as `review_states` already does in `persistence.dart`.

## How it fits together

- **`supabase/migrations/20260906120000_reviewer_notes.sql`** — the new table + RLS.
- **`app/lib/persistence.dart`** — `loadReviewerNotes`/`saveReviewerNote`, same shape as `loadReviewStates`/`saveSectionStatus`.
- **`app/lib/review_page.dart`**:
  - Notes load once at PR load, alongside review states (`_reviewerNotesBySectionId`), only when persistence is on — same gate as Agent context and Split, since a note needs a real section database row to attach to.
  - `_renderNoteEditor` is a small independent panel (textarea + Save), rendered under a section's diff when that section's note is open (`_openNoteSectionIds`) — same toggle pattern as Explain/Agent context.
  - Saving updates the in-memory map directly rather than reloading from Supabase, unlike comments — there's nothing else that could have changed this exact row, since only this one reviewer can ever write to it.

## What was tested

- `dart analyze` + `dart format` on the whole `app/` package: no issues.
- `dart test`: all 110 tests still pass (no new contract tests — `persistence.dart`'s existing functions, including the closely analogous `review_states` ones, have never had dedicated unit tests either, since they're thin, directly-observable Supabase calls rather than parsing/business logic).
- `dart pub global run webdev build`: a real production build succeeds with no compile errors.
- **Not yet tested against a real signed-in session** — no live pass confirming a note actually round-trips through Supabase and reappears correctly on reload.

## What's not done / known gaps

- **Not driven live yet**, same gap as `0039` — needs a real signed-in pass: write a note, reload the page, confirm it's still there and still invisible to a second reviewer account.
- **No note editing history** — saving overwrites, there's no "what did I think last time before I changed my mind" trail.
- **The new migration hasn't been applied to the live database yet** — needs `supabase db push` (or the equivalent deploy step), same blocker as `0039`'s Edge Function: no Supabase access token in this environment to run it.
