# 0043 — narrate-pr: a real bug found by actually trying it

## What changed

The first real, live, signed-in click-through of "Walk me through this PR" (against PR #50, which has real captured agent context from earlier VS Code extension testing) failed with "Could not walk through this PR right now." Milestone A/B's own verification never caught this — both throwaway test scripts passed an empty `agentContext`, so the one input dimension that actually broke it was never exercised.

## Root cause

Reproduced the exact real request directly against the deployed function to confirm it, rather than guessing:

- PR #50's 7 sections were all captured under one shared agent session, so all 7 carried the *same* prompt text. `_agentContextEntriesForNarrate` sent one entry per section regardless — 7 duplicated copies of the same text.
- `narrate-pr/index.ts`'s `buildPrompt` never subtracted the agent-context block's size from the budget before deciding how many sections would fit — it tracked the sections list's own size only. A large context block could silently starve section coverage without either loop knowing.
- Result: Groq ran out of completion tokens before finishing a valid document.

## The fix — real, not a band-aid

- **`app/lib/review_page.dart`**: `_agentContextEntriesForNarrate` now dedupes by the `(prompt, reasoning)` pair before sending — the actual fix, since sending identical text 7 times was never useful in the first place.
- **`supabase/functions/narrate-pr/index.ts`**: dedupes again defensively (a shared function shouldn't assume every caller is well-behaved) and caps the context block to 30% of the total prompt budget, properly subtracting its real size before the sections loop computes how much room it has left. This fixes the underlying accounting bug for any future caller, not just this specific duplication pattern.

Re-verified live against the exact same real request that failed: 200, hook correctly grounded in the real captured prompt ("Add a small reminders feature built in stages..."), all 7 sections covered across 4 sensible features (reminder model / store / digest / a trivial greeting fix).

## What was tested

- `deno fmt`/`lint`/`check`, `dart analyze`/`format`/`test`: all clean.
- **Real, live re-verification** against the actual failing request, reconstructed from real Supabase data (real section ids, real captured `ai_contexts` rows) rather than synthetic fixtures — confirmed both the failure and the fix against the real deployed function.

## What's not done

The underlying budget/dedup logic hasn't been stress-tested against a PR with genuinely many *distinct* real captured prompts (not just repeats) — the 30% cap should hold up, but that's reasoning from the fix's design, not a live-tested case.
