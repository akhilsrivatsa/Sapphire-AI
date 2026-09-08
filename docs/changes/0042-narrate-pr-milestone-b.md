# 0042 — "Walk me through this PR": Milestone B (the actual view)

## What changed

`narrate-pr` (Milestone A, `docs/changes/0041`) now has a real, visible UI. A prominent "Walk me through this PR" button sits above the file list — deliberately styled as the primary action, not just another optional tool, since this is the feature meant to directly cut review time. Clicking it opens a new "Walkthrough" tab: the hook (grounded in the real captured prompt when available), the overall summary, and one feature at a time with Prev/Next — title, risk badge, before/after/why, and that feature's actual diff (which can span more than one file, since a feature is section-scoped, not file-scoped).

## Design choices made while wiring this up

- **A new tab, not a replacement.** `ReviewWorkspaceTab.narrate` sits alongside Split, Files, Discussion, etc. — Files stays exactly as it was, one click away, same as Split's coexistence. The tab itself only ever appears once explicitly requested (`_narrateViewRequested`), same rule as Split's own tab.
- **Placed and styled as the primary action.** Split's entry button is a small outlined/dashed button; the walkthrough's is solid and dark (`.control-primary`'s treatment), sitting above Split's in the Files toolbar. This is a deliberate visual hierarchy decision, not an oversight — Split is a secondary tool (dividing work across people), the walkthrough is the thing meant to actually save time for one reviewer.
- **Diffs render read-only inside a walkthrough beat.** `_renderDiffLines` gained an `interactive` parameter (default `true`); the walkthrough passes `false`. Reusing the fully-interactive version here would have put two live `data-line`/inline-comment anchors on the same line in the DOM at once (one in the Files tab, one in the walkthrough) — selection, Show usage, and inline comments all stay anchored to the Files tab's one real copy. Read-only doesn't mean unreadable: the diff still renders with the same color-coding, just without a text cursor or clickable anchors.
- **Prev/Next reuses Dry Run's exact interaction pattern** (a single current-index, clamped, Prev/disabled-at-0, Next/disabled-at-end) rather than inventing a new step-navigation paradigm.
- **A dedicated risk-badge style, not a reuse of Explain's.** Explain's `.explain-risk-badge` only picks up its color nested inside a `.explain-risk-{level}` block — that structure doesn't fit inline in a heading row. Added `.narrate-risk-badge`/`.narrate-risk-{level}` instead, same underlying `--success`/`--warning`/`--danger` color tokens, styled as a compact inline chip.

## How it fits together

- **`app/lib/review_workspace.dart`** — `ReviewWorkspaceTab.narrate` added (value `narrate`, label "Walkthrough").
- **`app/lib/review_page.dart`**:
  - State: `_narrateResult`/`_narrateLoading`/`_narrateError`/`_narrateViewRequested`/`_narrateFeatureIndex`, plus a `NarratePrClient` field — same shape as the equivalent Split state.
  - `_loadCachedNarrative`/`_narratePr`/`_activateNarrateView` — same structure as `_loadCachedSplit`/`_splitThisPr`/`_activateSplitView`.
  - `_aiHintBySectionId`/`_agentContextEntriesForNarrate` — per-section (not per-file-deduped) versions of the hint-building helpers `split-pr` already uses, since a narrative groups by section.
  - `_renderNarrateEntryButton`/`_renderNarratePanel`/`_renderNarrateFeatureCard`/`_narrateRiskLabel` — the actual rendering.
  - `_attachNarrateListeners` — entry/run/recompute/retry/Prev/Next wiring, registered in the same render-time attach block as everything else.
  - `_renderDiffLines` gained the `interactive` parameter described above.
- **`app/web/styles.css`** — `.narrate-entry`/`.narrate-entry-btn` (primary CTA), `.narrate-hook`, `.narrate-feature`/`.narrate-feature-heading`/`.narrate-before-after`/`.narrate-why`, `.narrate-feature-sections`/`.narrate-section-file`/`.narrate-diff`, `.narrate-nav`/`.narrate-prev`/`.narrate-next`, `.narrate-risk-badge`/`.narrate-risk-{low,medium,high}`.

## What was tested

- `dart analyze`/`format`: clean across the whole `app/` package.
- `dart test`: all 120 tests still pass (no new ones this milestone — this is UI wiring/rendering, same kind of code as `_renderSplitPanel`'s own equivalent, which also has no dedicated unit tests).
- `dart pub global run webdev build`: succeeds, and this time genuinely exercises every new file (Milestone A's build check didn't, since nothing referenced them yet).
- **Not yet clicked through in a real browser.** Reasoned through and statically checked (index clamping, null-safety around a feature's sections, the entry-button/tab visibility gating matching Split's exact pattern), but this milestone hasn't had a real end-to-end pass the way `0037`'s VS Code extension or `0036`'s capture-token work did.

## What's not done / known gaps

- **No DAG, no cross-feature references shown at all** — Milestone A cut `references` generation from the LLM call (real reliability finding, see `0041`); Milestone C is where the graph itself gets built and this view gains something to point at.
- **No auto-chaptering for huge PRs** (Milestone D) — every PR gets one continuous feature list right now, however long.
- **Not driven live yet** — the next real step is opening this against PR #48/#50 in an actual signed-in browser session and confirming the whole click-through (entry button → hook/summary → Prev/Next → each feature's diff actually matches reality) works as designed.
- **No visual polish pass yet** (Milestone G) — this is deliberately "functional, plain styling" per the plan; typography/motion/DAG-theme work comes later, once the whole thing is proven to work end-to-end.
