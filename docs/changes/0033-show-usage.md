# 0033 — Show usage: real usages instead of invented scenarios

## What changed

The selection toolbar's second button used to be "Track state changes." Selecting an identifier and clicking it asked `explain-block` to invent 2-3 hypothetical example scenarios for how that variable might change — made up by the model, not grounded in anything the PR actually does.

That button is now "Show usage." Clicking it:

1. Runs a plain, deterministic text search (`findUsages` in `app/lib/usage_search.dart`) across every changed file in the PR, looking for the exact selected name as a whole word. This is regular Dart code, not an LLM call — instant, free, and always correct about what's really in the diff.
2. If it finds at least one real usage, sends just those matched lines (not whole files) to a new Edge Function, `find-usage`, which explains — grounded only in what it's shown — what happens at each usage and how the value/state flows across them in order.
3. Renders the results as a list. Clicking any usage scrolls the real diff to that exact line and briefly highlights it.

If the search finds zero usages, the LLM is never called at all — there's nothing to explain, and every call spends real quota (Gemini's free tier is capped at 20 requests/day).

The same action is also reachable from inside an already-open "Explain" panel: each variable name the explanation flagged as worth digging into (`notableVariables`) is now a clickable chip that runs the same usage search, rendered inline in that same panel.

## Why

Three things drove this, all raised in conversation:

- The old state trace was explicitly **hypothetical** — useful narrative, but not something a reviewer could trust as "this is what the code does." A reviewer asking "how is this variable used" wants the real answer.
- It's a natural pairing with the newly-added highlighting mechanism: results need somewhere real to point to, not just a filename and line number in text.
- It reuses the same reliability lesson from retiring eager `classify-pr` (`docs/changes/0032-selection-based-explain.md`): keep every LLM request small and pre-filtered. Searching first, client-side, and sending only the matched lines (never a whole file) sidesteps the token-budget failures that plagued the old whole-PR classification approach, regardless of how large the PR's files are.

## How it fits together

**Backend**: `supabase/functions/find-usage/index.ts` — new function, same `_shared/llm.ts` provider selection (Gemini/Groq) as `explain-block`. Request: `{ variableName, usages: [{ filePath, line, snippet }] }`. Response: `{ usages: [{ filePath, line, note }], flowSummary }`, each returned usage echoing its own `filePath`/`line` so the frontend can match notes back reliably instead of trusting array order.

`explain-block` lost its `variableName` parameter and `stateTrace` response field entirely — that mechanism doesn't exist anymore, on either side.

**Frontend**:
- `app/lib/usage_search.dart` (new) — `findUsages()`, the deterministic search, built on a new shared helper `numberedRealDiffLines()` in `diff.dart` that numbers a diff chunk's real (non-removed, non-header) lines exactly the way `review_page.dart`'s rendering already does for its `data-line` attributes. Kept in sync deliberately: a search result is only useful if it points at a line that actually exists in the rendered DOM.
- `app/lib/find_usage_contract.dart` / `find_usage.dart` (new) — pure response parsing and the Supabase functions client, same split as `explain_block_contract.dart` / `explain_block.dart`.
- `app/lib/review_page.dart` — the selection toolbar's second button is now "Show usage"; `_fetchUsage()` runs the search-then-explain flow; `_renderExplainPanel()` was restructured so its explain half and usage half render independently (either, both, or neither can be present, since "Show usage" from the toolbar never requests an explanation at all); `_highlightDiffLine()` is the new scroll-and-flash mechanism, looking an element up directly by its existing `data-file`/`data-line` attributes.
- `app/web/styles.css` — `.usage-panel`/`.usage-list`/`.usage-jump`/`.usage-flow-summary` etc. replace the old `.explain-trace-*` rules; `.diff-line-highlighted` is the new flash style.

## What was tested

- `dart analyze`: clean.
- `dart test`: all 90 tests pass, including new coverage — `usage_search_test.dart` (whole-word matching, skipping removed lines, cross-file search, the result cap, a missing-diff-text edge case) and `find_usage_contract_test.dart` (parsing, missing fields, a malformed entry dropped rather than throwing).
- `deno fmt` / `deno lint` / `deno check`: clean on both `find-usage/index.ts` and the edited `explain-block/index.ts`.

## What's not done / known gaps

- **Real browser verification is still missing** — same honest gap as `0032-selection-based-explain.md` flagged and never actually closed. The mouse-selection → search → highlight-and-scroll path has not been driven in an actual browser from this session.
- Usage search only looks at lines the diff actually renders (the changed hunks), not the whole file — a usage in an unchanged part of a file won't be found. This is deliberate (there's no `data-line` element to highlight for a line outside any hunk), not an oversight, but worth knowing.
- No cap on how many *files* are searched, only how many total matches are kept (20) — a very large PR with a very common short name could spend most of that budget on the first file or two.
