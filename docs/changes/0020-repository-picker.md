# Repository picker redesign

## What changed

The repository selector now matches the rest of the SapphireAI workspace
instead of relying on a browser-default select.

- Authenticated workspaces use a custom repository menu with separate owner
  and repository labels, Public/Private/External access badges, a selected
  state, and repository search when the connected list is large.
- The trigger keeps a stable size and clearly communicates the current
  repository before the reviewer opens another queue.
- Keyboard users can open the menu with the arrow keys, move through options,
  select with Enter, close with Escape, and search without leaving the menu.
- On narrow screens, the option list becomes a bottom-anchored sheet so it
  remains usable without clipping outside the viewport.
- Public preview and manual repository entry now use the same repository glyph,
  focus treatment, spacing, and explicit `Load queue` action.

## Data behavior

No repository data source changed. Authenticated menu options still come only
from the live `GitHubWorkspace` response. The selected slug is submitted through
the existing dashboard route builder, so repository access and preview rules
remain unchanged.

## Verification

- `dart analyze` completed with only the pre-existing filename notice for the
  unrelated untracked `app/lib/app_router 2.dart` duplicate.
- All 60 Dart tests passed.
- The public repository control was verified in the browser at desktop and
  390 px widths with no console warnings or errors.
- A release web build was completed before merge.
