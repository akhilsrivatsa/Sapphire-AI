alter table public.profiles
  add column plan text not null default 'trial',
  add column trial_started_at timestamptz not null default now(),
  add column trial_ends_at timestamptz not null default (now() + interval '14 days'),
  add column selected_repository_owner text,
  add column selected_repository_name text;

alter table public.profiles
  add constraint profiles_plan_check
    check (plan in ('trial', 'team')),
  add constraint profiles_selected_repository_check
    check (
      (selected_repository_owner is null and selected_repository_name is null)
      or
      (selected_repository_owner is not null and selected_repository_name is not null)
    );
