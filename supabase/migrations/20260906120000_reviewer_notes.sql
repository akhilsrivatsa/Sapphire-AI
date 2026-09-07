-- Private per-reviewer notes on a block (a section) -- a place to jot
-- something down for yourself while reviewing, picked back up next time
-- you open the same PR. Same shape and privacy pattern as review_states
-- (0001_init.sql): keyed by (section_id, reviewer_id), one row per
-- reviewer per block, visible only to the reviewer who wrote it -- not
-- the PR author, not any other reviewer.
create table public.reviewer_notes (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references public.sections(id) on delete cascade,
  reviewer_id uuid not null references auth.users(id) on delete cascade,
  body text not null,
  updated_at timestamptz not null default now(),
  unique (section_id, reviewer_id)
);

alter table public.reviewer_notes enable row level security;

create policy "reviewers can read their own notes"
  on public.reviewer_notes for select to authenticated using (auth.uid() = reviewer_id);
create policy "reviewers can insert their own notes"
  on public.reviewer_notes for insert to authenticated with check (auth.uid() = reviewer_id);
create policy "reviewers can update their own notes"
  on public.reviewer_notes for update to authenticated using (auth.uid() = reviewer_id) with check (auth.uid() = reviewer_id);
-- Clearing a note back to empty deletes the row (see saveReviewerNote in
-- persistence.dart) rather than leaving a blank one behind, so this
-- needs its own delete policy -- review_states has no equivalent since a
-- review decision always has a value, it's never "cleared".
create policy "reviewers can delete their own notes"
  on public.reviewer_notes for delete to authenticated using (auth.uid() = reviewer_id);
