# On-demand block explanation, backed by Gemini

## What changed

The primary "understand this code" interaction from `BACKEND.md`'s Phase A:
a reviewer clicks "Explain" on a section, gets a terse plain-English
explanation of just that block, and — if Gemini flags a variable as worth
tracing — can click it to see 2-3 concrete example scenarios showing that
variable's actual value at each step.

- `supabase/functions/explain-block/index.ts` (new) — takes one file's
  content plus the selected line range (and optionally a variable name),
  sends it to Gemini (`gemini-2.5-flash`, structured JSON output), returns
  `{ explanation, notableVariables, stateTrace? }`. Same numbered-lines
  trick as `classify-pr` for trustworthy line references, though this
  function doesn't actually need to echo line numbers back — kept for
  consistency and because the model reasons about "lines 42-58" more
  reliably when it can see them labeled.
- `app/lib/explain_block_contract.dart` (new) — pure response parsing,
  no Supabase/browser import, unit tested (5 new tests).
- `app/lib/explain_block.dart` (new) — the network wrapper
  (`ExplainBlockClient`), throws one `ExplainBlockUnavailable` for any
  failure (not configured, rate limited, bad response) since none of
  those are something a reviewer can act on differently.
- `app/lib/review_page.dart` — an "Explain" button on every section,
  an inline panel (not a page-wide drawer — multiple can be open at
  once), loading/error/loaded states, and variable-trace chips inside
  the loaded panel.
- `app/web/styles.css` — the button, panel, spinner, and trace-example
  styling.

## Why on demand, and why this specific interaction

Directly from the working session: "we don't want to show a bunch of AI
slop to the user without him even needing it." Nothing runs until a
reviewer explicitly clicks — no auto-generated narrative when a PR opens.
This is also why the file's content is fetched lazily, only for the one
file a reviewer actually asks about (`_files` is kept on `ReviewPage` so a
click handler can look it up), not eagerly for every changed file the way
`classify-pr` has to be (see `BACKEND.md`'s "No unsolicited output" note
for why classification is the one accepted exception).

The variable-state-trace mechanic was refined mid-session too: instead of
an abstract "narrate how this variable changes," it's now "give me 2-3
real examples of how the state changes" — concrete sample scenarios with
step-by-step values, the same mechanic `explain-pr`'s existing
`dataFlowTrace` field already uses, just scoped to one variable at a
hover point instead of a whole PR with an optional sample input.

## What was tested

- `dart analyze` — clean.
- `dart test` — full suite passes (67 tests, 5 new in
  `explain_block_contract_test.dart`).
- `webdev serve` — the app compiles and serves with the new button/panel
  wired in; no build errors.
- **Not tested against a real Gemini call**, same gap as `classify-pr`
  (`docs/changes/0022-gemini-code-classification.md`) — no
  `GEMINI_API_KEY` secret and no `SUPABASE_ACCESS_TOKEN` to deploy from
  this session's shell. The click flow itself (open panel → loading state
  → render result) was not exercised in a real browser either, since
  there's nothing live yet for it to call.

## What's not done

- **Deployment**, same as `classify-pr` — needs `supabase functions
  deploy explain-block --project-ref vtndflbwyjhpxdmuxzlb` plus the
  `GEMINI_API_KEY` secret.
- Once deployed: a real click-through in a browser, on a real PR, before
  trusting the output — especially the state-trace examples, which are
  the model reasoning about behavior, not real execution.
- The rest of Phase A (risk flagging, diagrams) is still unbuilt.
- The "live debugger" idea raised alongside this work is flagged but not
  scoped in `BACKEND.md` — deliberately not built here; see that doc's
  Phase A section for the two very different things it could mean.
