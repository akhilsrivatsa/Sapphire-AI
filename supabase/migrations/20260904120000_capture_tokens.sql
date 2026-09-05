-- Personal tokens for the AI-context capture pipeline (the CLI today,
-- an eventual IDE extension) -- replaces handing every capturing user
-- the service-role key (a master credential that bypasses row-level
-- security entirely) with something scoped to one real signed-in user,
-- the same way a GitHub personal access token works: shown once at
-- creation, only its hash ever stored, revocable.
--
-- This does NOT scope which ai_contexts rows a token can affect -- that
-- table is already shared/writable by any authenticated user (see
-- 0003_ai_contexts.sql's own reasoning: agent context describes the PR
-- itself, not one reviewer's private opinion). A capture token's only
-- job is proving "this request is really from a real SapphireAI user",
-- replacing the service-role bypass for that one check.
create table public.capture_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  token_hash text not null unique,
  label text,
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  revoked_at timestamptz
);

alter table public.capture_tokens enable row level security;

-- Deliberately narrower than ai_contexts: a user's own capture tokens
-- are private to them, unlike agent context itself.
create policy "users can read their own capture tokens"
  on public.capture_tokens for select to authenticated using (auth.uid() = user_id);
create policy "users can insert their own capture tokens"
  on public.capture_tokens for insert to authenticated with check (auth.uid() = user_id);
create policy "users can update their own capture tokens"
  on public.capture_tokens for update to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);
