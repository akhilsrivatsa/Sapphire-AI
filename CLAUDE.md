# CLAUDE.md

## Working agreement (read this first)

- **Don't scaffold, install, or write code until the plan, tech stack, and feature scope have been explicitly confirmed in conversation.** A plan-mode approval signal is not sufficient on its own — check in with plain-language confirmation before generating files.
- Decide things together: lay out options, ask, wait for an actual answer in the chat, then act. Don't fill in unstated preferences (frameworks, hosting, libraries) unilaterally and treat silence as agreement.
- Keep steps small and check in before big scaffolding jumps, not just at the very start.
- Commit modularly — one logical change per commit, not everything at once.
- No jargon in code (names, comments) — plain English over git/domain terms (e.g. `DiffChunk` not `Hunk`).
- Document what each function does — clear doc comments, not just relying on naming.
- Narrate what you're about to write before writing it, especially for anything more than a small edit.
- Before asking to merge a feature PR, write a plain-language explainer doc (what changed, why, how it fits together, what was actually tested) to `docs/changes/NNNN-short-name.md`, committed on that same PR branch — so review isn't blind.

## Project

DiffState — a structured review workspace for AI-assisted PRs. See `DESIGN.md` for what/why/architecture (kept up to date), and `PROGRESS.md` for current build status.

Repo: https://github.com/akhilsrivatsa/diffstate (public).
