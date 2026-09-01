# Exclude lockfiles from classification

## What changed

`classify-pr` no longer receives dependency lockfiles at all —
`code_classification_contract.dart` gains `isLockfile(filePath)` (matched
by exact basename: `package-lock.json`, `yarn.lock`, `pnpm-lock.yaml`,
`Gemfile.lock`, `Cargo.lock`, `poetry.lock`, `Pipfile.lock`,
`composer.lock`, `go.sum`, `mix.lock`, `npm-shrinkwrap.json`), checked in
`code_classification.dart` before a file is even added to the request
body.

## Why

Found live, testing a real private-repo PR
(`akhilsrivatsa/Analysis-Of-Music-Data-Sets#3`) that the user reported as
"filters still don't show up." That PR includes a 1.6MB
`package-lock.json`. Even with `classify-pr`'s already-fixed
provider-aware budget (`docs/changes/0026`), the request still 502'd —
but with a *different* error than before: Groq's own message said
`Requested 9475, Limit 8000` tokens, meaning the 20,000-character budget
alone wasn't a safe proxy for the real token count. JSON-heavy content
(lots of short, repetitive keys/punctuation) tokenizes roughly 2x denser
than the Dart source code the character budget was originally calibrated
against (`docs/changes/0026` found ~3.24 chars/token; this content came
in around ~2.1 chars/token).

Rather than shrink the character budget further (which would degrade
real source coverage across the board), the better fix is that a
lockfile was never something worth classifying in the first place — no
meaningful functions/classes/variables/branches/loops to badge, no
useful "may relate to" links belong on one. Excluding it removes the
problem at the source instead of just budgeting around it.

## What was tested

- `dart analyze` / `dart test` — clean, 83 tests (2 new for
  `isLockfile`: recognizes common lockfiles by basename regardless of
  directory, doesn't false-positive on real source files including one
  named `lockfile_parser.js`).
- Live-verified against the real PR that surfaced this: with the
  lockfile excluded, the same request that 502'd with a TPM overflow
  before now sends ~102,000 fewer characters of content. The TPM
  overflow itself is confirmed fixed.

## What's not done

- The same real PR still intermittently hits the **already-documented**
  `classify-pr`-on-Groq schema-complexity limitation
  (`docs/changes/0026`) for its remaining large real source files —
  this fix addresses the lockfile-specific failure mode, not that
  separate, already-decided-not-to-chase-further one.
- The lockfile list is a fixed set of well-known names, not a general
  "is this generated/vendor content" heuristic — a lockfile format not
  on the list (or a differently-named one) would still be sent.
