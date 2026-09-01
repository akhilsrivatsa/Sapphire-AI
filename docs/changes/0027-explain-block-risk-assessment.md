# Risk assessment in explain-block

## What changed

`explain-block`'s response gains a `risk` field:
`{ level: "low" | "medium" | "high", reason: string }`. This is
`BACKEND.md`'s Phase A item "flagging complicated/risky code paths" —
folded into the existing on-demand explain call rather than a new
button or endpoint, since it's triggered the same way (a reviewer
selecting a block and asking) and follows the same "no unsolicited
output" rule already established for this feature.

- `supabase/functions/explain-block/index.ts` — schema gains `risk`;
  system instruction gains an explicit guard against risk-inflation
  ("most code is low risk... don't inflate risk to seem thorough").
- `app/lib/explain_block_contract.dart` — new `RiskLevel` enum and
  `CodeRisk` class; `ExplainBlockResult.risk` is nullable and parsed
  leniently (an unrecognized level or missing reason just yields `null`,
  same lenient-parsing convention as `stateTrace`).
- `app/lib/review_page.dart` / `app/web/styles.css` — a colored risk
  badge (green/amber/red for low/medium/high) shown above the
  explanation text in the same panel.

## Why the risk-inflation guard

Without an explicit instruction to hold back, an LLM asked "how risky is
this" tends to over-flag routine code as at least "medium" to seem
thorough — which would make the signal useless (a badge on every single
section carries no information). The system instruction says most code
is low risk and to reserve medium/high for genuine complexity.

## What was tested

- `npx deno-bin fmt/lint/check` — clean.
- `dart analyze` / `dart test` — clean, 75 tests (4 new: parses a risk
  assessment, missing risk stays null, unrecognized level stays null,
  missing reason stays null).
- **Live-verified the actual judgment quality**, not just the JSON
  shape, against three real examples through the deployed function
  (Groq, `openai/gpt-oss-20b`):
  - A trivial string-interpolation function → `low`, correctly.
  - A cache that clears entirely on overflow instead of evicting the
    oldest entry → `low`. Arguably a stricter reviewer would call this
    `medium` (it's a real, debatable design choice) — real model
    calibration, not a bug, but worth knowing the label isn't
    infallible.
  - A genuine time-of-check-to-time-of-use race condition (balance
    checked, then an `await`, then the balance mutated with no lock) →
    `high`, with the reason correctly naming the exact race mechanism.
  This confirms the risk-inflation guard doesn't over-suppress real
  signal — the model reached `high` when the case actually warranted it.

## What's not done

- Not tested against Gemini specifically (Groq is the currently active
  provider) — worth a comparison once Gemini's daily quota allows it,
  since risk judgment is exactly the kind of thing that could vary more
  between models than structural classification does.
- No user-facing way yet to disagree with or dismiss a risk label — it's
  read-only.
