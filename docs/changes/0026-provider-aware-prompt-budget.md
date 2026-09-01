# Provider-aware prompt budget and windowed truncation

## What changed

Follow-up to `docs/changes/0025-configurable-llm-provider.md`, found live
within the same testing session:

- `_shared/llm.ts` gained `maxPromptChars()` — a per-provider character
  budget instead of the one fixed `MAX_CHARS_PER_FILE = 100000` both
  functions previously hardcoded. Gemini keeps 100,000; Groq gets 20,000.
- `_shared/llm.ts` gained `windowedNumberedContent()` — numbers every line
  by its real position in the file, then, only if the file doesn't fit
  the budget, keeps a window centered on the caller's selection instead
  of truncating from the top. Moved here (not left in `explain-block`)
  specifically so it could be unit tested, matching this project's
  existing convention that testable pure logic lives in `_shared/*.ts`,
  not in a `Deno.serve` handler file.
- `explain-block` now builds its prompt with `windowedNumberedContent()`
  instead of a flat top-of-file truncation.
- `classify-pr` now spends `maxPromptChars()` across every changed file
  *combined* (not per file), skipping remaining files entirely once the
  budget runs out, instead of truncating every file individually.
- 6 new Deno tests for `windowedNumberedContent`'s boundary cases
  (selection at the very start/end of a file, budget that fits without
  windowing, real line numbers preserved under windowing, omitted ranges
  noted at both ends).

## Why

Two real, live findings, in order:

1. **Groq's free-tier `openai/gpt-oss-20b` caps at 8,000 tokens/minute.**
   The 100,000-character budget from `docs/changes/0022` was sized for
   Gemini's context window, not Groq's per-request token budget. A real
   83,550-character file (`app/lib/review_page.dart`) — sent through
   `explain-block` for a selection around line 773 — blew straight
   through that cap in a single request and 502'd with Groq's own
   `rate_limit_exceeded` error naming the exact TPM limit.
2. **Simply lowering the shared cap for Groq would have reintroduced the
   exact bug fixed in `docs/changes/0025`'s predecessor** (the
   truncate-from-the-start bug that hid real diff chunks from
   `classify-pr`) — except worse for `explain-block`, which sends one
   specific selection: with a 20,000-character cap and top-of-file
   truncation, the selected block itself (at character offset ~29,000 in
   the file that triggered this) would fall entirely outside what the
   model ever saw. Windowing around the selection instead of the top of
   the file fixes this regardless of which provider's budget applies.

## What was tested

- `npx deno-bin fmt/lint/check/test` — all clean, including 6 new tests
  (13 total in `_shared/llm_test.ts` now, up from 7).
- Live-verified the exact real request that 502'd before the fix
  (`review_page.dart`, lines 773-780, via Groq) now returns a correct,
  coherent explanation of the actual code at those lines.
- Live-verified `classify-pr` against the same large real file on Groq —
  found a *second*, different real issue this way (see below), not
  fixed here.

## What's not done

- **`classify-pr` is unreliable on Groq for large, real files.** Tested
  directly against `app/lib/review_page.dart` (the same file that
  surfaced the TPM bug): 2 of 5 real attempts failed with Groq's
  `json_validate_failed` (the model couldn't produce output matching the
  schema; `failed_generation` came back empty). The other 3 attempts hit
  Groq's per-minute request-rate limit from rapid retesting, not this
  bug. Gemini handles the identical file correctly every time.
  Suspected cause: `classify-pr` still truncates from the start of a
  file rather than windowing (unlike `explain-block` after this change),
  which can hand the model a file cut off mid-function — plausibly
  harder for a smaller open-weight model to classify consistently under
  strict JSON constraints than a clean, complete file. Not fixed here —
  discussed directly and decided not to chase further for now: Groq is
  meant to unblock day-to-day testing, not be the guaranteed permanent
  provider, and `classify-pr` already works reliably on both providers
  for smaller/simpler files, and on Gemini regardless of size.
- If this becomes a real problem later, the two most likely fixes are:
  windowing `classify-pr`'s multi-file truncation the way
  `explain-block` now windows its single-file truncation (harder here
  since there's no single "selection" to center on — the whole file is
  the target), or trying a different Groq model with a higher effective
  reliability ceiling for this schema's complexity.
