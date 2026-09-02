# 0033 - Review intelligence workspace

## Summary

The pull request experience now organizes review work into four local tabs:
`Change map`, `Files`, `Discussion`, and `Validation`. The queue adds instant
pull request search, a recent-branches entry point, and a clearer intelligence
navigation area.

## Product behavior

- Change map groups loaded review sections by code area and shows progress,
  agent coverage, disagreements, and direct links back to changed files.
- Files keeps the existing diff, context, explain, and decision workflow.
- Discussion renders live GitHub reviews and pending reviewer requests.
- Validation renders live GitHub gates and a deterministic inventory of the
  changed application surfaces.
- Tabs and search are immediate local interactions with no route reload or
  network request.
- Mobile layouts place review content before approval and merge controls.

## Backend boundaries

Recent branches, GitHub comment threads, authored test plans, and aggregate
agent sessions are not available from current contracts. Their UI surfaces use
the compact `Needs backend data` marker and never render fixture records. The
required payloads are documented in `BACKEND.md`.

## Verification

- `dart analyze`
- `dart test`
- `dart pub global run webdev build --release`
- Desktop browser checks for all tabs, change-map file navigation, and queue
  search
- 390px responsive screenshot check for reading order and overflow
