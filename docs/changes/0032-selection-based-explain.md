# Selection-based explain, and retiring eager classification

## What changed

A real architecture reversal, decided directly with the user after
`classify-pr` kept failing on real PRs (`docs/changes/0022`, `0026`,
`0029`) despite three rounds of real fixes:

**Retired**: eager, PR-wide structural classification and everything
built on it.
- Deleted: `app/lib/code_classification.dart`,
  `code_classification_contract.dart`, `diagram_view.dart`,
  `mermaid_interop.dart`, and their tests.
- Removed from `models.dart`: `Section.codeKind` and `relatedSectionIds`.
- Removed from `review_page.dart`: the code-kind filter row, kind
  badges, "may relate to" chips, the "Diagram" button and panel, the
  eager `_loadCodeClassification` call that ran on every PR load.
- Removed from `index.html`: the Mermaid CDN bootstrap.
- `classify-pr` (the Edge Function) is left deployed but uncalled —
  deleting a live function is a separate action, not done here.

**Added**: real text-selection as the primary interaction. Select any
text inside a diff (not limited to a pre-defined chunk boundary) and a
floating toolbar appears with two actions:
- **Explain** — calls `explain-block` (unchanged) scoped to exactly the
  selected line range.
- **Track state changes** — shown only when the selection looks like a
  single identifier (`app/lib/selection_target.dart`); same call, with
  that identifier passed as `variableName`.

The per-section "Explain" button from `docs/changes/0023` still exists
too — both now share one underlying mechanism instead of two separate
ones. `_fetchExplanation` was generalized to take an explicit
`key`/`filePath`/`startLine`/`endLine` instead of deriving them from a
`Section` by id; a section click passes its own id and coordinates, a
selection passes a synthetic `sel:file|start|end` key and whatever the
reviewer actually selected. `_explainTargetsByKey` records what each key
refers to, so a later retry or "trace this variable" click can look it
up regardless of which kind of key it is.

### How line numbers get mapped from a raw browser selection

`_renderDiffLines` now wraps every real (non-removed) line in its own
`<span class="diff-line" data-line="N">`, where `N` is that line's
actual position in the file's current (head) version — computed by
walking forward from the diff chunk's own `startLine` (the same value
`diff.dart` already parses from the `@@ ... +c,d @@` header), incrementing
for every added/context line and *not* for removed lines (which don't
exist in the new file). The wrapping `<pre class="diff">` also carries
`data-file`.

On `mouseup`, `_handleSelectionChange` reads `window.getSelection()`,
walks up from both the start and end of the selection Range to the
nearest `data-line`/`data-file` ancestors, and rejects the selection
(hides the toolbar) if either endpoint has no line number, or the two
endpoints disagree on which file they're in.

### Why the toolbar lives outside `_render()`

This codebase's established pattern is a full re-render (rebuild the
whole page's HTML, replace `innerHTML`) on every state change. Doing
that in response to a text selection would destroy the very DOM nodes
the browser's selection is anchored to, wiping out the selection the
instant it was made. The floating toolbar is created once, appended
directly to `document.body` (not inside `outputElement`), and updated
by direct DOM manipulation (`style.display`, `style.left/top`) instead
of going through `_render()`. Once a toolbar button is actually clicked,
losing the selection is fine (expected, even) -- normal `_render()`
calls resume from that point, using `_renderPreservingScroll()` (an
existing, previously-built-but-unused helper) instead of a bare
`_render()` so an explain fetch doesn't reset scroll position while a
reviewer is reading through a long PR.

## Why retire the eager approach instead of continuing to fix it

Three real bugs were found and fixed in `classify-pr` over this session
(a token-budget miscalibration, a lockfile blowing the budget on its
own, a provider-aware budget). Each fix uncovered a new failure on the
next real PR tested. The last one (`json_validate_failed`, empty
`failed_generation`) is a genuine model-capability ceiling, not a
tunable parameter -- Groq's free `openai/gpt-oss-20b` struggles to hold
together a deeply-nested, many-item JSON schema (definitions and
references across potentially dozens of files) under constrained
decoding, independent of token budget.

Rather than keep chasing that ceiling, the fix is architectural: shrink
every request down to what a reviewer actually selects. A tiny, targeted
request -- one file, a handful of lines, a flat response schema -- is a
much easier target for constrained generation on either provider,
regardless of model size. This also more directly matches what was
asked for: "we don't want all of the variable classification everything
when [a] PR loads... we can do it on demand."

## What was tested

- `dart analyze` / `dart test` -- clean, 74 tests (5 new: 5 for
  `looksLikeIdentifier`'s pure regex logic, extracted into
  `selection_target.dart` specifically so it's testable without a real
  DOM).
- `webdev serve` -- compiles and serves clean with the new selection
  machinery wired in.
- **Not verified in a real browser.** This is the biggest honest gap in
  this change: the actual mouse-selection-to-line-number mapping, the
  floating toolbar's positioning, and the whole interaction end-to-end
  were never driven by a real browser from this session -- there's no
  way to do that here. The line-number-tracking logic in
  `_renderDiffLines` and the ancestor-walking logic in
  `_lineNumberFromNode`/`_filePathFromNode` were reasoned through
  carefully and match the same `startLine` semantics already proven
  correct elsewhere in this codebase (`Section.startLine`, used
  correctly by the now-removed classification code and by the
  per-section explain button), but this needs a real click-through
  before being trusted.

## What's not done

- **"Show usage"**, the third contextual action discussed (find other
  places a selected name is used, replacing what "may relate to" did) --
  deliberately not built this turn, flagged clearly as the next step.
  Should follow the same on-demand, selection-scoped pattern, with a
  flatter response schema than `classify-pr`'s ever was.
- No visual affordance yet indicating a line is selectable beyond a
  plain text cursor (`.diff-line { cursor: text; }`) -- no hover
  highlight or other hint that this text supports a contextual menu.
- Cross-file selections (dragging from one file's diff into another's)
  are rejected outright (no toolbar) rather than handled gracefully.
- The old code-kind filter, badges, "may relate to" links, and the
  relationship diagram have no replacement yet -- they were removed
  entirely, not rebuilt on the new model, per the immediate priority of
  fixing the actual reliability problem first.
