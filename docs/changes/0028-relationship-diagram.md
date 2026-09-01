# Relationship diagram + a real removed-file bug found live

## What changed

**1. Relationship diagram** — the last Phase A item from `BACKEND.md`.
A "Diagram" button next to "Explain" (only shown when a section has any
`relatedSectionIds`) renders the section and its related sections as a
small Mermaid flowchart.

- `app/lib/diagram_view.dart` (new, pure, unit tested) —
  `buildRelationshipDiagram(center, related)` builds Mermaid `flowchart
  LR` syntax directly from `Section.relatedSectionIds` — the exact same
  data already powering "may relate to" chips. No new LLM call, no new
  Edge Function. Undirected on purpose (plain `---` lines, not `-->`
  arrows) since that data doesn't track which side defines and which
  side calls, matching "may relate to"'s existing "a guess... not a
  guarantee" wording.
- `app/lib/mermaid_interop.dart` (new) — thin `dart:js_interop` binding
  to `window.renderMermaidDiagram`, matching the exact style of the
  removed `tree_sitter_interop.dart` (a global bootstrap function bound
  via `@JS('name')`).
- `app/web/index.html` — a lazy-load bootstrap for Mermaid (loaded from
  `cdn.jsdelivr.net` only when a reviewer first clicks "Diagram"), same
  pattern the old tree-sitter WASM loader used, per `frontend.md`'s rule
  that heavy review-only dependencies must not download on landing,
  onboarding, queue, or profile routes.
- `app/lib/review_page.dart` / `app/web/styles.css` — the button, an
  inline panel, and post-render Mermaid invocation (`_renderDiagrams()`,
  called once after every `_render()`, since the target `<pre
  class="mermaid">` elements only exist in the DOM after that HTML
  lands).

**2. A real bug found live, testing on an actual private repo PR**: the
"Explain" button was shown on every section, including ones for files
**removed** in that PR. A removed file has no content at the PR's head
commit — `github-app-pr-files` correctly returns `rawContent: null` for
`status === 'removed'` files — so clicking "Explain" there could never
work. It failed silently and confusingly: no network request ever
reached the backend (nothing to resolve), so from the outside it looked
like a broken deployment rather than what it actually was.

- `review_page.dart` gains `_hasResolvableContent(filePath)`, checked
  before rendering the "Explain" button at all. "Diagram" is unaffected
  -- it never needed file content in the first place.

## Why the diagram redesign

The original `BACKEND.md` plan called for "Gemini-generated diagram
structure." Once `classify-pr` was built and already computing real,
verified relationship data for "may relate to," generating a *second*,
independent structure via a fresh LLM call for the diagram would risk
disagreeing with what "may relate to" already told the reviewer --
worse, more expensive, and no better. Building the diagram from the same
already-fetched data is strictly better on every axis except one: it
can't discover relationships an LLM might invent that aren't already in
the classification data. Given classification is the thing establishing
what's "real" here, that's the correct trade.

## How the removed-file bug was found

Not synthetic -- a real report from testing a real private PR
(`akhilsrivatsa/Analysis-Of-Music-Data-Sets#3`) on the production Vercel
deployment. Investigated by:
1. Ruling out CORS (preflight against the real Vercel origin returned
   correct headers).
2. Ruling out a stale deploy (CI's `deploy.yml` had succeeded 2 minutes
   after the triggering merge).
3. Checking Supabase's real edge logs for the time window -- **zero**
   POST requests to `explain-block` or `classify-pr`, which is what
   pointed at a client-side failure before any network call, not a
   backend one.
4. Calling `github-app-pr-files` directly against the real PR with the
   service-role key -- confirmed every `node_modules/*` deletion (and
   `.DS_Store`, `Genre.js`) in that PR came back with `rawContent: null`,
   and confirmed the frontend had no logic to treat that differently
   from "removed" file section already being clickable.

## What was tested

- `dart analyze` / `dart test` -- clean, 81 tests (5 new for
  `buildRelationshipDiagram`: no-relations returns null, includes every
  node, undirected connections, unsafe-character replacement, valid
  flowchart syntax with a distinct center-node style).
- `webdev serve` -- compiles and serves clean with both changes wired in.
- Mermaid rendering itself was **not** live-verified in an actual
  browser (no way to drive one from this session) -- the generated
  Mermaid syntax was checked for correctness by hand and by the unit
  tests, but whether it actually *renders* correctly needs a real
  browser check.

## What's not done

- Real browser verification of the Mermaid rendering (see above) --
  worth a manual pass before trusting this fully.
- The diagram is undirected; a real directed DAG would need
  `code_classification_contract.dart` to start tracking which side
  defines vs. references, a real data-model change, not attempted here.
- `_hasResolvableContent` only catches the case confirmed live (a
  private-repo file with both `rawContent` and `rawContentUrl` null). A
  public-repo file whose `raw_url` GitHub returns but later 404s isn't
  caught up front -- it still fails, just with the existing generic
  error at fetch time instead of the button being hidden.
