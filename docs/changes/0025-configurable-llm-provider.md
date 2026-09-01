# Configurable LLM provider (Gemini or Groq)

## What changed

New `supabase/functions/_shared/llm.ts`: a provider-neutral
`generateStructuredJson({systemInstruction, prompt, schemaName, schema})`
that both `classify-pr` and `explain-block` now call instead of importing
`npm:@google/genai` directly. The actual provider is chosen at runtime by
the `LLM_PROVIDER` secret (`"gemini"` or `"groq"`, defaults to `"gemini"`
so nothing changes unless it's explicitly set). Callers author one schema
in a small neutral `JsonSchema` shape; the module converts it to whichever
provider's real format is needed (`toGeminiSchema` / `toGroqJsonSchema`)
and returns the already-parsed JSON either way, with one shared set of
typed errors (`LlmNotConfigured`, `LlmAuthError`, `LlmRateLimited`,
`LlmApiError`, `LlmParseError`) regardless of which vendor actually served
the request.

`classify-pr` and `explain-block` were both rewritten to use this instead
of calling Gemini directly. Their actual prompts, schemas' field meanings,
and truncation caps are unchanged — only how the call gets made moved.

## Why

Found live, mid-testing: Gemini's free tier caps `gemini-3.6-flash` at
**20 requests per day, per project** — a hard daily quota
(`GenerateRequestsPerDayPerProjectPerModel-FreeTier`), not a short burst
limit. The error's own "retry in 2s" hint is misleading; the real
constraint resets once a day. That's far too low to actually develop
against — every PR load and every Explain click burns one call.

Discussed directly: full swap to Groq (its free tier is 50-700x more
generous depending on model) vs. keep Gemini and enable billing. Decided
on neither exclusively — make the provider configurable instead, so
Gemini (already verified working) stays the real path once billing is
sorted, and Groq is available for unblocked day-to-day testing, without
either one being dead code.

## What was tested

- `npx deno-bin fmt --check`, `lint`, `check`, and `test` all pass clean
  on `_shared/llm.ts`, `_shared/llm_test.ts`, `classify-pr/index.ts`, and
  `explain-block/index.ts` — real Deno tooling, not guessed. (`deno`
  isn't on `PATH` directly in this shell; `npx deno-bin` fetches a real
  binary on demand and was discovered mid-session — same tool the
  `github-pr-control` CI job already uses.)
- 7 new Deno unit tests for both schema converters (nullable-union
  flattening, required/additionalProperties enforcement for Groq's strict
  mode, recursion into nested properties/items) — all pass, alongside the
  7 pre-existing `_shared` tests, none of which broke.
- Deployed and confirmed the schema conversion produces a byte-for-byte
  equivalent shape to the original hand-written Gemini schema (checked
  directly with `deno run` against both), so the Gemini path's real
  behavior shouldn't have changed — **not re-verified with an actual live
  Gemini call**, since the day's quota was already exhausted finding this
  bug in the first place.
- `dart analyze` / `dart test` — untouched by this change, still clean
  (71 tests).

## What's not done

- **`GROQ_API_KEY` is not set yet.** The Groq path is written and unit
  tested but has never made a real call — unlike Gemini, which was
  verified live multiple times earlier in the same session before the
  quota was found.
- The real Gemini path should get one more live smoke test once the
  daily quota resets (or billing is enabled), just to confirm this
  refactor didn't change its actual behavior, not just its schema shape.
- No fallback between providers — if the selected one is misconfigured or
  quota-exhausted, the request just fails with a clear error; it doesn't
  automatically retry against the other provider.
