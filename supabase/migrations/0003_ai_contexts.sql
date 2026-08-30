-- Captured AI agent context, stored properly instead of the
-- git-committed .diffstate/agent-context.json sidecar phase 11A/11B
-- used to prove the UI and capture tool out. Same reason review state
-- never lived in local storage: a git file has no access control at
-- all -- anyone who can read the repo's history can read every
-- captured prompt and reasoning summary, forever. This does not remove
-- the sidecar-file path (the frontend still reads it today); it's the
-- destination a future capture-tool version and frontend read path can
-- move to without changing what "agent context" means on either side.
--
-- Matched to a diff section the same way the sidecar manifest already
-- is -- by file path, plus an optional start line for a file with more
-- than one changed section -- not by section_id, since the capture tool
-- may well run before anyone has ever opened this PR in DiffState (and
-- so before any `sections` rows exist for it).

create table public.ai_contexts (
  id uuid primary key default gen_random_uuid(),
  pull_request_id uuid not null references public.pull_requests(id) on delete cascade,
  file_path text not null,
  start_line integer,
  agent_name text not null,
  model_name text not null,
  captured_at timestamptz not null default now(),
  prompt_version integer not null default 1,
  prompt text not null,
  reasoning_summary text not null,
  outcome_summary text not null,
  confidence_label text not null,
  provenance text not null check (provenance in ('agent', 'human', 'mixed')),
  disagreement_detected boolean not null default false,
  disagreement_summary text,
  created_at timestamptz not null default now(),
  unique (pull_request_id, file_path, start_line)
);

-- One row per timeline entry (prompt/plan/tool/decision/edit/check),
-- kept in its own table rather than a JSON column so a future query
-- ("every disagreement across my PRs") doesn't need to unpack JSON.
create table public.ai_context_activities (
  id uuid primary key default gen_random_uuid(),
  ai_context_id uuid not null references public.ai_contexts(id) on delete cascade,
  position integer not null,
  kind text not null check (kind in ('prompt', 'plan', 'tool', 'decision', 'edit', 'check')),
  title text not null,
  detail text not null,
  time_label text not null,
  command text,
  unique (ai_context_id, position)
);

create table public.ai_context_evidence (
  id uuid primary key default gen_random_uuid(),
  ai_context_id uuid not null references public.ai_contexts(id) on delete cascade,
  position integer not null,
  label text not null,
  detail text not null,
  file_path text not null,
  location_label text not null,
  unique (ai_context_id, position)
);

-- Same trust boundary already used for pull_requests/sections: any
-- signed-in DiffState user can read/write. Agent context describes how
-- a PR was built -- a shared, PR-level fact like the diff itself, not
-- one reviewer's private opinion -- so it follows that pattern, not
-- review_states' per-reviewer-only one.
alter table public.ai_contexts enable row level security;
alter table public.ai_context_activities enable row level security;
alter table public.ai_context_evidence enable row level security;

create policy "authenticated users can read ai contexts"
  on public.ai_contexts for select to authenticated using (true);
create policy "authenticated users can insert ai contexts"
  on public.ai_contexts for insert to authenticated with check (true);
create policy "authenticated users can update ai contexts"
  on public.ai_contexts for update to authenticated using (true) with check (true);

create policy "authenticated users can read ai context activities"
  on public.ai_context_activities for select to authenticated using (true);
create policy "authenticated users can insert ai context activities"
  on public.ai_context_activities for insert to authenticated with check (true);

create policy "authenticated users can read ai context evidence"
  on public.ai_context_evidence for select to authenticated using (true);
create policy "authenticated users can insert ai context evidence"
  on public.ai_context_evidence for insert to authenticated with check (true);
