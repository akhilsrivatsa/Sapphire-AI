# Restore code classification, powered by Gemini

## What changed

Rebuilds the code-kind filter and "may relate to" links that were removed
in `docs/changes/0021-remove-tree-sitter.md`, this time backed by Google
Gemini instead of a real parser:

- `supabase/functions/classify-pr/index.ts` (new) — sends every changed
  file's full content to Gemini (`gemini-2.5-flash`, structured JSON
  output), asking for every function/class/variable/branch/loop and every
  place a named definition gets referenced elsewhere in the PR.
- `app/lib/code_classification_contract.dart` (new) — the pure matching
  logic: maps Gemini's response back onto diff chunks by stable id. Same
  two-pass algorithm the tree-sitter version used (full-range containment,
  not midpoint; cross-file name matching for the call graph), just fed by
  an LLM response instead of a real AST. No Supabase/browser import, so
  it's unit-testable without a network call — matches this project's
  existing convention (`pull_request_feed_contract.dart` is the same
  shape).
- `app/lib/code_classification.dart` (new) — the thin network wrapper
  (`analyzeChangedFiles`), same function name and signature the deleted
  tree-sitter version used, so `review_page.dart`'s integration is
  effectively a drop-in swap of the import.
- `app/lib/models.dart`, `app/lib/review_page.dart`,
  `app/lib/demo_review.dart`, `app/web/styles.css` — `Section.codeKind`
  and `relatedSectionIds`, the filter UI, the kind badge, and the
  "may relate to" chips are all back, now extended to five kinds
  (`function`/`class`/`variable`/`branch`/`loop`) instead of the original
  three, per the actual ask ("if/else, switch statements, loops etc.").

## Why Gemini instead of a real parser again

Same reasoning as the removal: tree-sitter only ever covered 5 languages.
An LLM covers any language a real PR might be written in, at an accepted
~90% accuracy trade-off. See `BACKEND.md`'s "Planned" section for the full
philosophy (LLM-first for understanding, deterministic where GitHub
already hands us the facts for free, on-demand for everything except this
one eager classification pass).

The trick that makes Gemini's reported line numbers trustworthy: every
line sent to it is pre-numbered (`buildPrompt` in the Edge Function). The
model echoes a number that's already there rather than counting from
scratch — the same reason tools like Cursor return correct line numbers.

## What was tested

- `dart analyze` — clean.
- `dart test` — full suite passes, including 6 new tests in
  `app/test/code_classification_test.dart` covering: a chunk fully
  contained by one definition gets labeled; a chunk bigger than any single
  definition (the whole-new-file case) stays unclassified rather than
  mislabeled; a definition and its call site in a different file get
  linked both directions; a self-reference inside a definition's own body
  does not link to itself; a reference to a name nothing in the PR defines
  is ignored; a file in the response with no matching diff chunks is
  ignored.
- **Not tested against a real Gemini call.** This session's shell has
  neither a `GEMINI_API_KEY` Supabase secret nor `SUPABASE_ACCESS_TOKEN`
  to deploy the function at all. The TypeScript wasn't type-checked
  locally either — no `deno` CLI available in this shell. The Gemini
  client/schema shapes used (`GoogleGenAI`, `ai.models.generateContent`,
  `config.responseSchema` with the `Type` enum, the `ApiError` class) were
  verified against the SDK's own README and `src/types.ts` on GitHub
  before writing this, not guessed from training-data memory, but the
  function has never actually run.

## What's not done

- **Deployment.** Needs `supabase functions deploy classify-pr
  --project-ref vtndflbwyjhpxdmuxzlb` from an environment with
  `SUPABASE_ACCESS_TOKEN` set, plus a `GEMINI_API_KEY` secret.
- Once deployed, worth a real click-through on an actual PR before
  trusting the output — this is the first time this repo has made a real
  Gemini API call, and the accuracy trade-off this whole approach rests on
  (~90%, estimated not measured) hasn't been checked against anything
  real yet.
- The rest of Phase A in `BACKEND.md` (on-demand block explanation, state-
  change narration, risk flags, diagrams) is still unbuilt — this PR is
  only the eager classification piece.
