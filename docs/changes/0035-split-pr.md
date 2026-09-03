# 0035 — Split this PR into smaller pieces

## What changed

A new "Split" tab in the review workspace, alongside Change map/Files/Discussion/Validation -- but unlike those, it isn't shown by default. The tab bar only gains a "Split" entry once a reviewer clicks a small, dashed-border "Split this PR into smaller pieces" button in the Files toolbar; only that explicit click reveals the tab at all (`_splitViewRequested` in `review_page.dart`). This was a same-day fix after initial testing found the tab just sitting in the bar for every PR whether anyone wanted it or not -- every other on-demand feature this session waits to be asked before doing anything *or being shown*, and the first version of Split only got the first half right.

Once revealed, clicking through asks the model for two things: a short summary of what the *whole PR* does, and a proposal for grouping its changed files into a small number of smaller, logically independent pieces — e.g. "the new rate limiter," "tests for it," "an unrelated typo fix" — each with a title and a one-paragraph summary, ordered as the recommended review sequence. The tab reads top to bottom as "here's what this PR does" → "here's the pieces, review them in this order." Clicking "Review this group" on any of them filters the existing Files view down to just that group's files, with a banner ("Reviewing split group: X — Show the whole PR") to get back to the full diff.

The whole-PR summary (`overallSummary`) was added same-day, after initial testing surfaced that the first version jumped straight to an unordered list of groups with no framing — it didn't say what the PR as a whole was doing, and didn't explicitly present the group order as a recommendation.

**These groups are purely an internal SapphireAI concept.** Nothing is ever pushed back to GitHub as real pull requests — it's a different lens on the same PR, not a new artifact on GitHub. Marking a section reviewed from inside a filtered group updates the exact same `review_states` row the full-PR view would; there's no separate review-state model for a "sub-PR."

The result is cached in Supabase (`pr_splits`/`pr_split_groups`/`pr_split_group_files`) once computed, so reopening the same PR — by the same or a different reviewer — shows the same split rather than paying for a fresh LLM call every time it's opened. "Recompute" explicitly replaces it.

This is Phase D from `BACKEND.md`'s own roadmap ("auto-split a big PR into an ordered story"), built now, out of sequence, ahead of Phases B and C, at the user's explicit request.

**Two more same-day additions, both from user feedback after the first version shipped:**

1. **Grounded in real captured AI agent context, when available.** If this PR was built with a coding agent whose session got captured (Phase 11 — `ai_contexts` and friends, already loaded client-side into `_agentContextBySectionId` for the existing agent-context filter), `_splitThisPr()` now pulls a short per-file hint (that file's captured outcome summary) and the distinct captured prompts across the whole PR, and sends both to `split-pr` alongside the file stats. The model is told to ground `overallSummary` and the grouping in this real context rather than guessing purely from file names. For a PR with no captured context (most PRs, today), this is simply empty and changes nothing.
2. **A second grouping shape, chosen by the model, not the reviewer.** The original version only ever produced non-overlapping clusters ("this concern", "that concern"). The prompt now describes two shapes and asks the model to pick whichever fits: clusters for a PR that bundles multiple unrelated changes, or **overlapping depth passes** — start with the shape of the change (types/interfaces/scaffolding), then progressively deeper layers (core logic, integration/wiring, callers) — for a PR that's really building one feature end-to-end, where the same file can legitimately belong to more than one layer. The schema's file-coverage rule relaxed from "each file in exactly one group" to "each file in at least one group" to allow this. Layer names aren't fixed categories (no hardcoded "proto files" or similar) — the model names them after what it actually finds in the PR.

## Why this needed a different design than Explain/Show usage/Dry run

Every other on-demand feature built this session works by scoping the LLM request down to exactly what's selected — that's *why* they're reliable. Splitting a whole PR is inherently different: it needs to see the PR's overall shape to propose a sensible grouping, which is structurally closer to the eager, whole-PR `classify-pr` approach that kept failing in practice and got retired for exactly that reason (see `BACKEND.md`'s "Removed" section — a token-budget overflow, a lockfile blowing the budget on its own, and finally a genuine model-capability ceiling on complex nested schemas).

The fix: **never send full file content to the model for this.** Only file paths, added/removed line counts, and hunk-header trailing context (the bit of surrounding code GitHub's diff format often includes on the `@@ ... @@` line itself, e.g. `class Foo {`) — all computed client-side from diffs already loaded, via a new pure function `summarizeDiff()` in `diff.dart`. This keeps the prompt's size a function of how many files changed, not how large those files are, which is what actually caused every prior overflow. A 200-file PR full of enormous generated files costs the same few KB of prompt as a 200-file PR of tiny ones.

## How it fits together

**Database**: `supabase/migrations/20260903120000_pr_splits.sql` — three new tables (`pr_splits`, `pr_split_groups`, `pr_split_group_files`), normalized rather than one JSON column, following the same reasoning as `ai_context_activities`/`ai_context_evidence`. Same RLS trust boundary as `sections`/`ai_contexts` (any signed-in user can read/write — a shared PR-level fact, not private opinion), plus delete (unlike the append-only `ai_contexts` family), since recomputing a split needs to replace the old one. A same-day follow-up, `20260903150000_pr_splits_overall_summary.sql`, adds `overall_summary text not null default ''` to `pr_splits` for the whole-PR summary above.

**Backend**: `supabase/functions/split-pr/index.ts` — takes `{ files: [{ path, additions, deletions, hunkContexts?, aiHint? }], overallGoalHints? }`, returns `{ overallSummary, groups: [{ title, summary, filePaths }] }`, capped at 8 groups. Same `_shared/llm.ts` provider selection as every other function. `fillMissingFiles()` deterministically appends a fallback "Other changes" group for any input file the model's response didn't cover — see "known gaps" below for why this exists.

**Frontend**:
- `app/lib/diff.dart` — new `summarizeDiff()` computes `FileChangeStats` (additions, deletions, hunk contexts) from a file's diff text alone.
- `app/lib/pr_split_contract.dart` / `pr_split_client.dart` — pure parsing and the Edge Function client, same split as every other feature this session. `SplitPrClient.splitPr()` takes optional `aiHintByFilePath`/`overallGoalHints`.
- `app/lib/review_page.dart` — `_aiHintByFilePath()`/`_overallGoalHints()` build the agent-context enrichment from `_agentContextBySectionId`, which was already loaded for the existing agent-context filter -- no new fetch.
- `app/lib/pr_split_persistence.dart` (new) — direct Supabase table reads/writes for caching, following the manual multi-query join pattern already established in `agent_context_supabase.dart` (load the parent row, then `.inFilter()` the children, no embedded-select syntax).
- `app/lib/review_workspace.dart` — `ReviewWorkspaceTab` gained a `split` case.
- `app/lib/review_page.dart` — `_splitThisPr()`/`_loadCachedSplit()` drive the fetch/cache lifecycle; `_renderSplitPanel()` renders the tab; `_activeSplitGroupFilePaths` is ANDed into the existing `visibleSections` filter in `_render()` (the same mechanism the agent-context filter already uses), so "Review this group" needed no new filtering machinery, just one more condition on what already existed. `_splitViewRequested` gates whether the Split tab button renders at all in the tab bar; `_activateSplitView()` (wired to the Files-toolbar entry button) sets it, switches to the tab, and -- if nothing's been computed or loaded yet -- kicks off the split immediately, collapsing "reveal the tab" and "run the split" into one click for the common first-time case.

## What was tested

- `dart analyze`: clean.
- `dart test`: all 107 tests pass, including new coverage — `diff_test.dart` (`summarizeDiff`: line counting, hunk-context extraction, null/empty input) and `pr_split_contract_test.dart` (parsing the overall summary and groups, missing fields, a malformed group dropped rather than throwing).
- `deno fmt` / `deno lint` / `deno check`: clean on `split-pr/index.ts`.
- `dart compile js`: succeeds.

## What's not done / known gaps

- **Real browser verification is still missing** — the same honest gap flagged in every prior explainer this session (`0032`, `0033`, `0034`) and never actually closed. The full click-through (Split this PR → see groups → Review this group → filtered Files view → Show the whole PR) has been reasoned through and compiled, never driven in an actual browser.
- ~~The response isn't re-validated against the input file list.~~ **Fixed same-day, found live**: a real test run against the depth-layer prompt (below) silently dropped 4 of 7 input files from the response despite the prompt asking for every file to appear. `fillMissingFiles()` in `split-pr/index.ts` now deterministically checks the response afterward and appends a fallback "Other changes" group for anything missed, rather than trusting the model's compliance.
- **No guided, ordered walkthrough.** The original Phase D plan described presenting groups "one at a time, head to tail." What shipped lets a reviewer pick any group via "Review this group," with no forced sequence, no cross-group progress tracking, and no "mark this group done, move to the next" flow.
- **A very large PR (hundreds of files) could still, in principle, hit a provider's budget** even with per-file stats kept tiny — `split-pr` caps at 200 files server-side, and the frontend doesn't currently trim before sending. Not expected to matter at realistic PR sizes, but not proven against a real huge PR either.
