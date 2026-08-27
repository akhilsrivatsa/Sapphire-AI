-- Fixes RLS blocking upsert() on pull_requests/sections: the original
-- schema only granted insert + select, but upsert() does an UPDATE when a
-- matching row already exists (e.g. reopening a PR that was already
-- loaded before) -- there was no policy allowing that, and Postgres RLS
-- denies anything with no matching policy by default.

create policy "authenticated users can update pull requests"
  on public.pull_requests for update
  to authenticated
  using (true)
  with check (true);

create policy "authenticated users can update sections"
  on public.sections for update
  to authenticated
  using (true)
  with check (true);
