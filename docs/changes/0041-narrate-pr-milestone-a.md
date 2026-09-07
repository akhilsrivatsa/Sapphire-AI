# 0041 — "Walk me through this PR": Milestone A (backend)

## What changed

The first slice of a much bigger redesign: `narrate-pr`, a new Edge Function that turns a PR's real changed sections into a guided narrative — a hook, a short overall summary, and an ordered sequence of "features" (concern-scoped beats, each with before/after/why and a risk level). No UI yet — this milestone is the backend and data layer only, verified directly against real PR data.

This is the first piece of a large, multi-milestone plan (`/Users/akhil/.claude/plans/ai-native-code-review-workspace-hidden-shamir.md`) that came out of an extended design conversation: the user's core complaint was that even with everything shipped so far (Explain, Show usage, Dry run, Split, Comments, Notes), a reviewer still has to read every raw diff line to understand a PR — nothing compresses the "figure out what changed and why" part, which is the biggest chunk of a 20-minute review. The target: something closer to a 5-minute recap than a full diff read.

## Why sections, not files — and why grouped by feature/concern

Every prior PR-wide feature in this codebase (`split-pr`) groups by *file*. The user specifically corrected this during design: real PRs often touch the same file for more than one reason (a file can serve two different features in the same PR), so file-level grouping is structurally wrong for a narrative. `splitDiffIntoChunks` already breaks a diff into **sections** (one per hunk) for exactly this reason — `narrate-pr` uses that same granularity, letting one feature's beat span multiple sections across different files, or multiple disjoint sections within the same file, while a file that serves two unrelated concerns can legitimately show up in two different features.

## Why the hook is grounded in real captured agent context

Rather than an AI paraphrase of the diff, the hook leads with the real captured prompt (Phase 11's `ai_contexts`) when one exists — "You asked for: ..." — matching the user's framing that the story should open with the real ask, not a guess at it. Entirely optional: with no captured context (most PRs), everything still generates fully from diff stats alone, same as `split-pr` already does unconditionally.

## A real reliability finding, and a real scope cut in response

The original design (and this doc's own early draft) had each feature carry a nested `references` list — its connections to other features, for an eventual DAG. Two live test runs against Groq (`openai/gpt-oss-20b`, this project's configured provider) hit real failures:

1. First: `json_validate_failed` — a straightforward complexity-ceiling failure, matching the exact class of problem `BACKEND.md`'s "Removed" section already documents for `classify-pr`'s retirement. Fixed by flattening `references` from a nested-under-each-feature list to a flat top-level edge list (also just a better representation for a graph regardless).
2. Second, worse: the model undercounted badly — 7 real sections collapsed into a single feature — and separately omitted a required top-level key entirely, most likely running out of completion budget before finishing.

Rather than keep tuning around it, `references` generation was cut from this call entirely. The Dart types and `confirmNarrateReferences()` (the deterministic verifier, reusing `find-usage`'s existing word-boundary search) are already built and ready — they just don't have anything to verify yet. References become their own, separately-scoped call when the DAG milestone (Milestone C) actually needs them, rather than staying bundled into an already-dense request. This is the same "cut what's unreliable, don't fight it" pattern this project has followed every other time a similar ceiling showed up (`fillMissingFiles`, `find-usage` replacing the hypothetical "state trace").

After the cut (plus tightening every field's `maxLength` and adding explicit terseness instructions — which also directly serves the "5-minute recap" goal, not just the token budget), both real PRs tested cleanly:

- **PR #48** (2 sections): 1 feature ("LRU Cache Implementation"), full coverage.
- **PR #50** (7 sections): 4 features (core / digest / store / tests), full coverage, no fallback needed.

## How it fits together

- **`supabase/functions/narrate-pr/index.ts`** — the new Edge Function. Same conventions as `split-pr`: `_shared/llm.ts`'s `generateStructuredJson`, never sends full section content (only cheap per-section diff stats, via `summarizeDiff` applied per section instead of per file), `fillMissingSections()` mirrors `split-pr`'s exact `fillMissingFiles()` safety net.
- **`app/lib/narrate_pr_contract.dart`** — parsing (`NarratePrResult`/`NarrateFeature`/`NarrateFeatureReference`), plus `confirmNarrateReferences()` kept as a pure top-level function specifically so it stays unit-testable without a network call (`NarratePrClient` itself can't be — it imports Supabase's browser-only auth storage, same reason `pr_split_client.dart` has no direct test either).
- **`app/lib/narrate_pr_client.dart`** — calls the function, runs the parsed result through `confirmNarrateReferences`.
- **`app/lib/narrate_pr_persistence.dart`** — caching, same delete-then-insert shape as `pr_split_persistence.dart`.
- **`supabase/migrations/20260907120000_pr_narratives.sql`** — 4 tables (`pr_narratives`, `pr_narrative_features`, `pr_narrative_feature_sections`, `pr_narrative_references`), same RLS pattern as `pr_splits`.

## What was tested

- `deno fmt`/`lint`/`check` on the Edge Function: clean.
- `dart analyze`/`format`: clean across the whole `app/` package.
- `dart test`: all 120 tests pass (10 new: 7 parsing, 3 for `confirmNarrateReferences`).
- `dart pub global run webdev build`: succeeds (though nothing calls these new files yet, so this doesn't exercise them specifically — that becomes a real check once Milestone B wires them into `review_page.dart`).
- **Real, live verification**: deployed the function and migration for real, then ran a throwaway script (deleted after use) that fetched real diff data for PR #48 and #50 via the GitHub API, chunked it with the exact same `splitDiffIntoChunks`/`summarizeDiff` logic the app itself uses, and POSTed it straight to the deployed function — both produced sensible, fully-covering narratives, shown above.

## What's not done / known gaps

- **No UI at all yet** — this is backend + data only. Milestone B (`review_page.dart` wiring: the "Walk me through this PR" entry point, the beat-by-beat view) is next.
- **References/DAG generation deferred** — see above; scoped to its own future call when Milestone C needs it, not yet designed.
- **Cache-invalidation semantics inherited, not re-verified**: `pr_narratives` is cached per `pull_request_id` with no automatic invalidation on new commits, matching `pr_splits`' existing (already-shipped) behavior exactly.
- **No live-driven test of `fillMissingSections`' fallback path** — its logic is a direct mirror of `split-pr`'s already-proven `fillMissingFiles`, and both real test runs happened to get full model coverage on their own, so the fallback branch itself wasn't exercised live this time (only reviewed/type-checked).
