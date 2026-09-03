# 0034 — Dry run: a simulated step-through debugger

## What changed

A third selection-toolbar action, "Dry run," alongside "Explain" and "Show usage." Selecting any block of code and clicking it opens a small form: type sample input values (freeform, e.g. `amount = '12.50', count = 3`) or click "Generate sample data" to have the model invent some. Clicking "Run" fetches one simulation — a step-by-step narration of what the block does with those inputs, one real line and its variable state per step — then "Next"/"Prev" walk through it, highlighting the current line in the diff each time.

This is the *simulated* interpretation of the "live debugger" idea that had been flagged, but deliberately left unscoped, in `BACKEND.md` since Phase A was first planned. The other interpretation — real code execution with real breakpoints — needs a sandboxed runtime per language and a real security boundary for untrusted PR code, a much larger and separate infrastructure project. This closes only the simulated half, and says so directly in the UI: every result is labeled "simulated, not real execution."

## Why

Raised directly in conversation: wanting to see a variable's state change as you step through code, with the changing line highlighted — essentially a debugger experience — plus the ability to feed in (or generate) sample data. Confirmed as a new, separate action rather than folding it into "Show usage," since the two answer different questions: usage search finds real occurrences across the whole PR; dry run simulates one hypothetical run through a single selected block.

## How it fits together

**Backend**: `supabase/functions/dry-run-trace/index.ts` — new function, same `_shared/llm.ts` provider selection and `windowedNumberedContent()`/`maxPromptChars()` prompt-budget handling as `explain-block`. Request: `{ filePath, content, startLine, endLine, inputsText? }`. `inputsText` is deliberately left as freeform text rather than a structured map of name/value pairs — the model interprets whatever the reviewer typed, however phrased, which is simpler and more forgiving than requiring one exact input syntax client-side. Response: `{ inputs: [{ name, value }], steps: [{ line, note, variables: [{ name, value }] }] }` — the *whole* step sequence (capped at 12 steps) in one call. "Next"/"Prev" never re-call the function; they just move an index through the already-fetched array. A selected block is small and bounded, so there's nothing to gain from a fresh LLM call per click, only latency and wasted quota.

**Frontend**:
- `app/lib/dry_run_contract.dart` / `dry_run.dart` (new) — pure response parsing and the Supabase functions client, same split as `find_usage_contract.dart` / `find_usage.dart`.
- `app/lib/review_page.dart` — the selection toolbar gained a third button. `_actOnSelection` now takes a `_SelectionAction` (explain / usage / dryRun) instead of a single bool flag. Unlike the other two actions, clicking "Dry run" doesn't fetch anything by itself (`_dryRunRequestedKeys` just marks the panel's dry-run section as open, rendering the sample-input form) — the real request only fires from `_runDryRun()` once the reviewer clicks "Run" or "Generate sample data," since this is the one action that genuinely depends on input the reviewer hasn't given yet. `_stepDryRun()` moves the shown step index and re-highlights via the existing `_highlightDiffLine()` (built for "Show usage," reused as-is here). `_resetDryRun()` clears a fetched result so the input form reappears for a different run.
- `app/web/styles.css` — `.dryrun-panel`/`.dryrun-input-row`/`.dryrun-step`/`.dryrun-nav` etc., visually matching the existing `.explain-panel`/`.usage-panel` language, plus a small `.dryrun-simulated-tag` badge next to the section heading so the "this is simulated" caveat is always visible, not just in a one-time message.

## A bug found and fixed along the way

While testing "Show usage" (from the previous change, `0033-show-usage.md`) live, it looked like clicking the button "didn't do anything." The panel was actually rendering correctly — even the loading spinner, immediately — but it's appended at the *end* of its file's whole diff block (see `_renderOpenSelectionPanelsForFile`), which on a long file can be well below the current scroll position. Nothing scrolled the reviewer there, so a real, working result was invisible. Fixed by adding `_scrollToPanel()`, called right after a selection-toolbar action opens a panel — every `.explain-panel` now carries a `data-panel-key` attribute so it can be found and scrolled into view. This fix applies to all three toolbar actions, not just usage.

## What was tested

- `dart analyze`: clean.
- `dart test`: all 97 tests pass, including new coverage in `dry_run_contract_test.dart` (parsing, missing fields treated as empty, malformed step/variable entries dropped rather than throwing).
- `deno fmt` / `deno lint` / `deno check`: clean on `dry-run-trace/index.ts`.
- `dart compile js`: succeeds (catches interop issues `dart analyze` can miss).

## What's not done / known gaps

- **Real browser verification is still missing** — same honest gap flagged in `0032` and `0033` and never actually closed this session. The full click-through (select → Dry run → type or generate inputs → Run → Next/Prev → highlight) has not been driven in an actual browser from this session, only reasoned through and compiled.
- The simulation is exactly that — a simulation. The model can be wrong, especially for code that depends on external state (I/O, network calls, other files) it can't see. The UI labels this but doesn't (and can't) verify it.
- No limit on how many times a reviewer can click "Run" with different inputs for the same block — each is a fresh, real LLM call. Not a problem at today's usage, but worth knowing if this becomes a heavily-used feature.
