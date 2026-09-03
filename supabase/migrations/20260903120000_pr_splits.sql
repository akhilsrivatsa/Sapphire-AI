-- Caches the result of "split this PR" -- a reviewer-triggered action
-- (never automatic) that proposes grouping a PR's changed files into
-- smaller, independently reviewable logical pieces. These groups are
-- purely an internal SapphireAI concept: nothing here is ever pushed
-- back to GitHub as real pull requests. Cached per PR so recomputing
-- (a real LLM call, see supabase/functions/split-pr) only happens when a
-- reviewer explicitly asks, and every reviewer who opens the same PR
-- sees the same split rather than each paying for and getting a
-- possibly-different one.
--
-- Normalized into child tables rather than one JSON column, same
-- reasoning as ai_context_activities/ai_context_evidence (0003_ai_contexts.sql):
-- keeps a future query ("which group is file X in") plain SQL instead of
-- unpacking JSON.

create table public.pr_splits (
  id uuid primary key default gen_random_uuid(),
  pull_request_id uuid not null references public.pull_requests(id) on delete cascade,
  computed_at timestamptz not null default now(),
  unique (pull_request_id)
);

create table public.pr_split_groups (
  id uuid primary key default gen_random_uuid(),
  pr_split_id uuid not null references public.pr_splits(id) on delete cascade,
  position integer not null,
  title text not null,
  summary text not null,
  unique (pr_split_id, position)
);

create table public.pr_split_group_files (
  id uuid primary key default gen_random_uuid(),
  pr_split_group_id uuid not null references public.pr_split_groups(id) on delete cascade,
  file_path text not null,
  unique (pr_split_group_id, file_path)
);

-- Same trust boundary as pull_requests/sections/ai_contexts: a proposed
-- split describes the PR's own shape, a shared fact every reviewer
-- should see the same version of, not one reviewer's private opinion.
-- Delete is needed (unlike ai_contexts, which is append-only) because
-- recomputing a split for the same PR replaces the old one.
alter table public.pr_splits enable row level security;
alter table public.pr_split_groups enable row level security;
alter table public.pr_split_group_files enable row level security;

create policy "authenticated users can read pr splits"
  on public.pr_splits for select to authenticated using (true);
create policy "authenticated users can insert pr splits"
  on public.pr_splits for insert to authenticated with check (true);
create policy "authenticated users can delete pr splits"
  on public.pr_splits for delete to authenticated using (true);

create policy "authenticated users can read pr split groups"
  on public.pr_split_groups for select to authenticated using (true);
create policy "authenticated users can insert pr split groups"
  on public.pr_split_groups for insert to authenticated with check (true);
create policy "authenticated users can delete pr split groups"
  on public.pr_split_groups for delete to authenticated using (true);

create policy "authenticated users can read pr split group files"
  on public.pr_split_group_files for select to authenticated using (true);
create policy "authenticated users can insert pr split group files"
  on public.pr_split_group_files for insert to authenticated with check (true);
create policy "authenticated users can delete pr split group files"
  on public.pr_split_group_files for delete to authenticated using (true);
