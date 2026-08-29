# PR #10: Agent context review experience (phase 11A)

## What problem this solves

A plain diff shows what changed but loses the useful context from the agent session that produced it. Reviewers cannot tell which code was accepted directly from an agent, which parts a human edited, what prompt initiated the work, which sources supported a decision, or where the human and agent disagreed.

This change builds the first review experience for that information. It deliberately presents concise reasoning summaries and observable activity rather than private hidden chain-of-thought.

## What changed

### Frontend

**Agent context model**: `app/lib/agent_context.dart` defines the frontend contract for provenance, prompt versions, reasoning and outcome summaries, evidence, and a chronological activity timeline. It also defines the four queue filters and keeps their matching logic independent from the DOM.

**Interactive review queue**: sections with captured context now show provenance directly above the diff: Agent generated, Human edited, or Agent + human. Disagreements get a separate amber signal. The queue can be filtered to all changes, agent-backed changes, human-edited changes, or disagreement moments.

**Context drawer**: selecting Agent context opens a right-side workspace containing the originating prompt, a concise reasoning summary, the resulting behavior, confidence, evidence, and meaningful prompt/plan/tool/decision/edit/check events. On narrower screens it becomes an overlay; on phones it uses the full viewport.

**Local demo route**: `?demo=agent-context` renders a realistic five-section checkout PR without GitHub, Supabase, or authentication. It uses the same review page and event listeners as the production route, while keeping review decisions in memory.

**Real-PR manifest**: a public PR can now include `.diffstate/agent-context.json`. The versioned sidecar maps captured context to a changed file and optional start line. The app fetches it from the PR head, validates the payload, attaches each entry to the matching real diff section, and excludes the metadata file itself from review. PR #1 carries a labeled fixture capture for end-to-end verification.

**Responsive pass**: the existing review workspace now has mobile behavior for the sidebar, file navigation, filters, diff cards, action controls, and agent drawer. The page itself has no horizontal overflow at 390 px; intentionally wide controls and code use their own local scrolling regions.

**Unified product surface**: the remaining legacy visual rules were removed and replaced with one review system shared by real PRs, the context drawer, local preview, and hosted authentication. The interface now uses a dense graphite navigation rail, a neutral review canvas, rectangular command controls, consistent provenance colors, and an operational split auth layout. The sidebar also tracks the file nearest the review viewport so navigation reflects where the reviewer is working.

**Unambiguous account handling**: the sign-in screen now labels the repository as the review target instead of letting its owner look like the current account. Once signed in, the sidebar shows the actual reviewer identity from GitHub metadata and provides a visible sign-out action. OAuth errors are cleaned from the callback URL and shown instead of silently falling through.

**Safe localhost preview**: local builds no longer send reviewers into an OAuth flow that may fall back to the hosted site when localhost is not in Supabase's redirect allowlist. The sign-in screen offers an explicit public-PR preview instead. `preview=1` loads real GitHub data, keeps decisions in memory, and marks the sidebar as Preview; hosted review still requires GitHub identity and persists decisions normally.

### Backend

No backend implementation changes are included. This PR does not modify `supabase/migrations/` or `supabase/functions/`. Agent context is currently supplied through the versioned repository sidecar; any future ingestion API, retention policy, or database schema will be implemented and reviewed in a separate backend PR.

For private PRs, the frontend can read a complete manifest when it is newly added because GitHub includes the whole file in the patch. Supporting modified or truncated manifests requires a separate backend change that returns trusted manifest content through the GitHub App function.

## How it fits together

The review page owns a map from section id to `AgentContext`. The demo route fills it directly with local fixture data. Real PRs populate it by parsing the repository-owned manifest and translating file/line references into the stable IDs of the fetched diff chunks.

Selecting a filter calls the pure `matchesAgentContextFilter()` function and re-renders the same section list. Selecting Agent context stores one open section id and re-renders with its drawer. Review status controls continue to use the existing persistence path for real PRs; demo mode explicitly disables those writes.

This keeps the phase 11A frontend contract useful for the next phase without pretending capture already exists. An editor extension, agent event export, or server-side ingest can later populate the same shape.

## What was actually tested

- `dart analyze` with no issues.
- `dart test`: 27 tests passed, including manifest mapping, private-PR patch fallback and validation, CORS-safe GitHub raw URL handling, agent-context filters, reviewer identity fallbacks and avatar validation, and the existing tree-sitter tests.
- `webdev build --release` completed successfully.
- Compiled app tested in the in-app browser at the default 1280 x 720 viewport, 1024 x 768, and 390 x 844.
- Verified all four filters, including automatic drawer closure when the selected section is filtered out.
- Verified the disagreement drawer includes the human correction and final decision context.
- Verified review status updates while the context drawer is open.
- Verified prompt expand/collapse, close button, tablet backdrop close, mobile full-screen drawer, and no page-level horizontal overflow on mobile.
- Verified the redesigned real-PR queue, mixed-provenance drawer, local preview auth state, filter interaction, review status updates, and active-file sidebar tracking in the in-app browser.

## Deliberately not included

- No database migration or Supabase persistence for agent context.
- No automatic listener or importer for an editor or agent chat session; the manifest is currently produced by the caller or fixture setup.
- No raw chain-of-thought storage or display.
- No fabricated agent context on real GitHub PRs.
