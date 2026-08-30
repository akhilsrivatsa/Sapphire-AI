-- Public app-facing profile data for Supabase Auth users. Credentials and
-- provider tokens remain in auth.users and are never exposed through this
-- table. Each signed-in user can only read and update their own profile.
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  github_login text,
  display_name text,
  avatar_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

grant select, insert, update on table public.profiles to authenticated;

create policy "users can read their own profile"
  on public.profiles for select
  to authenticated
  using ((select auth.uid()) = id);

create policy "users can insert their own profile"
  on public.profiles for insert
  to authenticated
  with check ((select auth.uid()) = id);

create policy "users can update their own profile"
  on public.profiles for update
  to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

create index profiles_github_login_idx on public.profiles (github_login)
  where github_login is not null;
