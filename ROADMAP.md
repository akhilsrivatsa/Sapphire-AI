# Roadmap

Feature-level build order. Each v0 step should be something you can actually see/test working before moving to the next.

## v0

1. **View a real PR's diff** — open the app with a PR's owner/repo/number, see every changed file and its diff rendered. No review actions yet, just proving fetch-and-display works.
2. **Section-level review actions** — LGTM / Needs changes / Deferred buttons per section. Not saved yet — resets on reload.
3. **Persistence (multi-session memory)** — decisions survive closing and reopening the page, via browser local storage.
4. **File navigation** — sidebar of changed files in a smarter-than-alphabetical order, with resolved/total counts per file.
5. **Quick-approve** — one-click shortcut for trivial sections instead of the full flow.

## Later phases

6. Browser extension — icon-next-to-the-PR launcher, so you don't manually type PR URLs into the app.
7. Swap local storage for real Supabase + sign-in — state syncs across devices.
8. GitLab adapter.
9. AI-assisted filtering / within-diff relationship suggestions (Gemini + Edge Function).
10. Private repo support (GitHub App).

## Parked ideas (not scoped yet)

- "Dev mode" vs "review mode" — whether/how the PR author's own interaction with the tool differs from a reviewer's. Not defined yet.
