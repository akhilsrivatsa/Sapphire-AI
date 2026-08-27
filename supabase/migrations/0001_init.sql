-- DiffState v0 schema.
-- Run this once in the Supabase project's SQL Editor (dashboard -> SQL Editor -> paste -> Run).

create extension if not exists pgcrypto;

-- One row per PR DiffState has ever loaded.
create table public.pull_requests (
  id uuid primary key default gen_random_uuid(),
  owner text not null,
  repo text not null,
  number integer not null,
  title text,
  url text,
  created_at timestamptz not null default now(),
  unique (owner, repo, number)
);

-- One row per reviewable chunk of a PR's diff. stable_id is the hash
-- computed in diff.dart (file path + normalized chunk text) — same chunk
-- gets the same row across reloads; an edited chunk gets a new stable_id
-- and therefore a new row, so it's treated as unreviewed rather than
-- silently keeping a stale decision.
create table public.sections (
  id uuid primary key default gen_random_uuid(),
  pull_request_id uuid not null references public.pull_requests(id) on delete cascade,
  file_path text not null,
  stable_id text not null,
  start_line integer not null,
  end_line integer not null,
  is_simple boolean not null default false,
  created_at timestamptz not null default now(),
  unique (pull_request_id, stable_id)
);

-- One row per (section, reviewer) review decision. Each reviewer only
-- ever sees their own rows (enforced below) — decisions stay private per
-- reviewer, by design, not a bug.
create table public.review_states (
  id uuid primary key default gen_random_uuid(),
  section_id uuid not null references public.sections(id) on delete cascade,
  reviewer_id uuid not null references auth.users(id) on delete cascade,
  status text not null check (status in ('lgtm', 'needs_changes', 'deferred')),
  updated_at timestamptz not null default now(),
  unique (section_id, reviewer_id)
);

-- pull_requests and sections just describe PR/diff structure, not
-- anyone's opinion of it — any signed-in reviewer can read/write them,
-- but only if they're signed in at all (no anonymous access).
alter table public.pull_requests enable row level security;
alter table public.sections enable row level security;

create policy "authenticated users can read pull requests"
  on public.pull_requests for select
  to authenticated
  using (true);

create policy "authenticated users can insert pull requests"
  on public.pull_requests for insert
  to authenticated
  with check (true);

create policy "authenticated users can read sections"
  on public.sections for select
  to authenticated
  using (true);

create policy "authenticated users can insert sections"
  on public.sections for insert
  to authenticated
  with check (true);

-- review_states is where privacy actually matters: a reviewer can only
-- ever see or change their own decisions, never anyone else's.
alter table public.review_states enable row level security;

create policy "reviewers can read their own review states"
  on public.review_states for select
  using (auth.uid() = reviewer_id);

create policy "reviewers can insert their own review states"
  on public.review_states for insert
  with check (auth.uid() = reviewer_id);

create policy "reviewers can update their own review states"
  on public.review_states for update
  using (auth.uid() = reviewer_id)
  with check (auth.uid() = reviewer_id);
