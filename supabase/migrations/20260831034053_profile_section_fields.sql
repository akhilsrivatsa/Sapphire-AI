alter table public.profiles
  add column role_title text,
  add column company text,
  add column review_focus text not null default 'balanced';

alter table public.profiles
  add constraint profiles_display_name_length_check
    check (display_name is null or char_length(display_name) <= 80),
  add constraint profiles_role_title_length_check
    check (role_title is null or char_length(role_title) <= 80),
  add constraint profiles_company_length_check
    check (company is null or char_length(company) <= 80),
  add constraint profiles_review_focus_check
    check (
      review_focus in (
        'balanced',
        'correctness',
        'security',
        'performance',
        'maintainability'
      )
    );
