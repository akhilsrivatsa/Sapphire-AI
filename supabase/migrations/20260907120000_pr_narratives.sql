-- Caches "Walk me through this PR" results (narrate-pr) -- a richer shape
-- than pr_splits (0034), since a feature can span several sections
-- (possibly across files, possibly several disjoint hunks in the same
-- file) and features reference each other, forming a real graph rather
-- than a flat list of groups.
--
-- Same access pattern as pr_splits: any authenticated user can read/write,
-- since a narrative describes the PR itself, not one reviewer's private
-- opinion of it (matches ai_contexts/sections/pr_splits, not the strictly
-- private review_states/reviewer_notes pattern).
create table public.pr_narratives (
  id uuid primary key default gen_random_uuid(),
  pull_request_id uuid not null references public.pull_requests(id) on delete cascade,
  hook text not null,
  overall_summary text not null,
  entry_point_section_id uuid references public.sections(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (pull_request_id)
);

create table public.pr_narrative_features (
  id uuid primary key default gen_random_uuid(),
  pr_narrative_id uuid not null references public.pr_narratives(id) on delete cascade,
  -- The model's own short id for this feature (e.g. "lru-cache") -- kept
  -- alongside the real uuid so pr_narrative_references can point at it
  -- without a lookup, and so re-saving a recomputed narrative doesn't need
  -- to preserve ids across runs.
  model_feature_id text not null,
  position integer not null,
  title text not null,
  before_text text not null,
  after_text text not null,
  why text not null,
  risk text check (risk in ('low', 'medium', 'high')),
  unique (pr_narrative_id, model_feature_id)
);

create table public.pr_narrative_feature_sections (
  pr_narrative_feature_id uuid not null references public.pr_narrative_features(id) on delete cascade,
  section_id uuid not null references public.sections(id) on delete cascade,
  primary key (pr_narrative_feature_id, section_id)
);

create table public.pr_narrative_references (
  id uuid primary key default gen_random_uuid(),
  from_feature_id uuid not null references public.pr_narrative_features(id) on delete cascade,
  to_feature_id uuid not null references public.pr_narrative_features(id) on delete cascade,
  via_symbol text not null,
  reason text not null,
  -- Computed client-side in Dart (narrate_pr_client.dart's
  -- confirmReferences()), not by the model -- true means viaSymbol was
  -- actually found as real text in both features' real section diffs,
  -- false means it's an AI-inferred-only claim. Saved so a reloaded
  -- narrative shows the same honesty label without recomputing.
  confirmed boolean not null default false
);

-- Same trust boundary as pr_splits: a narrative describes the PR's own
-- shape, a shared fact every reviewer should see the same version of.
-- Delete policies exist on every child table, not just the root, since a
-- cascading delete still needs RLS permission on each row it removes.
alter table public.pr_narratives enable row level security;
alter table public.pr_narrative_features enable row level security;
alter table public.pr_narrative_feature_sections enable row level security;
alter table public.pr_narrative_references enable row level security;

create policy "authenticated users can read pr narratives"
  on public.pr_narratives for select to authenticated using (true);
create policy "authenticated users can insert pr narratives"
  on public.pr_narratives for insert to authenticated with check (true);
create policy "authenticated users can delete pr narratives"
  on public.pr_narratives for delete to authenticated using (true);

create policy "authenticated users can read pr narrative features"
  on public.pr_narrative_features for select to authenticated using (true);
create policy "authenticated users can insert pr narrative features"
  on public.pr_narrative_features for insert to authenticated with check (true);
create policy "authenticated users can delete pr narrative features"
  on public.pr_narrative_features for delete to authenticated using (true);

create policy "authenticated users can read pr narrative feature sections"
  on public.pr_narrative_feature_sections for select to authenticated using (true);
create policy "authenticated users can insert pr narrative feature sections"
  on public.pr_narrative_feature_sections for insert to authenticated with check (true);
create policy "authenticated users can delete pr narrative feature sections"
  on public.pr_narrative_feature_sections for delete to authenticated using (true);

create policy "authenticated users can read pr narrative references"
  on public.pr_narrative_references for select to authenticated using (true);
create policy "authenticated users can insert pr narrative references"
  on public.pr_narrative_references for insert to authenticated with check (true);
create policy "authenticated users can delete pr narrative references"
  on public.pr_narrative_references for delete to authenticated using (true);
