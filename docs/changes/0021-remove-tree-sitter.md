# Remove tree-sitter code classification

## What changed

Deleted `app/lib/tree_sitter/` (the WASM-based parser, structural code
classification, and within-diff call-reference detection built in Phase 9,
PR #8) along with everything built on top of it:

- `app/test/tree_sitter/code_analysis_test.dart`
- The code-kind filter (Functions / Classes / Variables) in `review_page.dart`
- The "may relate to" chips linking sections that plausibly call each other
- The `web-tree-sitter` WASM bootstrap script in `app/web/index.html`
- The `.kind-badge` / `.related-links` / `.related-chip` CSS in `styles.css`
- `Section.codeKind` and `Section.relatedSectionIds` in `models.dart`

`demo_review.dart`'s fixture data was updated to drop those two fields; the
rest of the agent-context demo is untouched.

## Why

The project is moving to an LLM-first approach (Google Gemini) for code
understanding — structural classification, call graphs, state-change
narration, risk flags, and on-demand explanations, all as one family of
LLM calls instead of a mix of deterministic parsing plus LLM narration.

Two reasons this made sense as a full removal rather than running both side
by side during the MVP:

1. **Coverage.** The tree-sitter classifier only ever covered 5 languages
   (Dart, JS/JSX, TS/TSX, Python — see the now-deleted
   `language_registry.dart`). A real GitHub PR can be in anything. An LLM has
   no such gap.
2. **Not worth maintaining two systems for the same job.** Keeping the old
   deterministic path running while building the new LLM-based one would
   mean maintaining two answers to "what kind of code is this" during the
   MVP phase, for no real benefit — the plan is to swap in the LLM version,
   not run both.

The accepted trade-off, discussed directly: an LLM trades some accuracy
(estimated ~90%, unmeasured) for full language coverage. For a tool that
helps a human reviewer understand code faster rather than replacing their
judgment, that's an acceptable bar — the reviewer still has the real diff in
front of them. See `BACKEND.md`'s "Planned" section for the full reasoning
and the philosophy this sits under (LLM-first for understanding, deterministic
for facts already available for free from GitHub's diff API, on-demand only —
never auto-generated for a whole PR on load).

## What was tested

- `dart analyze` — clean, no issues.
- `dart test` — full suite passes (56 tests; the 10 tree-sitter-specific
  tests were removed along with the code they tested, not left broken).
- Not tested live in a browser as part of this change — this is a pure
  removal with no new UI to click through. The code-kind filter and "may
  relate to" links are simply gone from the rendered page now.

## What's not done

- No replacement yet. The code-kind filter and relate-to links do not exist
  in any form until the Gemini-based structural classification (Phase A in
  `BACKEND.md`) ships.
- `docs/changes/0008-tree-sitter-code-classification.md` and
  `docs/changes/0013-private-repo-content-and-code-kind-filter.md` are left
  as-is — historical record of what was built and why, even though the
  feature itself is gone. `BACKEND.md`, `DESIGN.md`, and `PROGRESS.md` were
  updated to say clearly that the feature was removed, rather than rewriting
  history.
