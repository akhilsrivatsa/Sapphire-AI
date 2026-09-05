-- Adds a whole-PR summary alongside the per-group summaries already on
-- pr_split_groups -- so a reviewer sees "here's what this whole PR does"
-- before "here's what each smaller piece does", not just an unordered
-- list of pieces with no framing. Nullable-with-default rather than
-- backfilling: any split computed before this column existed is still
-- valid, just without an overall summary until it's recomputed.
alter table public.pr_splits
  add column overall_summary text not null default '';
