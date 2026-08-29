# PR #8: Code classification and within-diff relationships via tree-sitter (phase 9)

## What problem this solves

Right now, every section in a diff looks the same — there's no sense of "this one's a whole new function" versus "this one's a one-line variable tweak," and no way to tell that a changed function and the place that calls it (also changed in this same PR) are related. Reviewers have to hold that context in their head. This phase adds a first, deliberately modest pass at surfacing it automatically: a badge on each section showing what kind of code it touches, and links between sections that plausibly relate to each other.

Built with tree-sitter (a real parser, run in the browser via WASM) rather than an LLM — see the earlier conversation in this repo's history for why: it's deterministic (same input always gives the same output) and cheap enough to run on every file in a PR without per-PR API cost.

## What changed

**`app/lib/adapters/code_host.dart`** — `ChangedFile` gained `rawContentUrl`, and a new `fetchRawContent()` does a plain HTTP GET for it. Section classification needs the actual file, not just a diff snippet with a few lines of context around each change.

**`app/lib/adapters/github_adapter.dart`** — now reads `raw_url` from GitHub's file-list API response into `rawContentUrl`.

**`app/lib/tree_sitter/language_registry.dart`** (new) — maps a file's extension (`.dart`, `.js`, `.jsx`, `.ts`, `.tsx`, `.py`) to the tree-sitter grammar that can parse it. A file with no entry here just doesn't get classification — same graceful fallback as any other unsupported case.

**`app/lib/tree_sitter/syntax_node.dart`** (new) — `SyntaxNode`, the plain-Dart shape of a parsed tree, pulled out of `tree_sitter.dart` into its own file with zero imports. It used to live in `tree_sitter.dart` alongside the JS interop bindings, which meant anything using it dragged in browser-only code. Splitting it out means the classification logic below can be unit-tested on the plain Dart VM.

**`app/lib/tree_sitter/code_analysis.dart`** (new) — the actual classification logic:
- `findDefinitions()` walks a parsed file and finds every function/class/variable declaration that has a name.
- `enclosingDefinition()` finds the smallest definition whose line range contains a given line — used to label a diff section by what it's inside.
- `plausiblyReferences()` is a crude word-boundary check for whether some text mentions a given name.

**`app/lib/tree_sitter/pr_analysis.dart`** (new) — `analyzeChangedFiles()` ties it together for a whole PR: parses every file it can, classifies each diff section by what definition encloses it, then does a second pass linking every definition to every other section (in any file) whose text plausibly mentions its name. Best-effort throughout — a file with no grammar, a failed fetch, or a parse error is skipped, never treated as blocking.

**`app/lib/models.dart`** — `Section` gained `codeKind` (the classification, or null) and `relatedSectionIds`.

**`app/lib/review_page.dart`** — `load()` now calls `analyzeChangedFiles()` after fetching files (wrapped in its own try/catch — a failure here shows the PR normally, just without the extra labels). Each section renders a kind badge when known, and clickable chips linking to related sections, using a new per-section anchor id.

## How it fits together

```
load PR → fetch changed files (already had this)
            │
            ├─ split into diff chunks (already had this)
            │
            └─ analyzeChangedFiles(files, chunks)
                 │
                 for each file with a known language + raw_url:
                   fetch full source → parse with tree-sitter → findDefinitions()
                   │
                   for each chunk in that file:
                     enclosingDefinition() → codeKind
                     remember "this name is defined by this section"
                 │
                 second pass: for every defined name, check every OTHER
                 section's diff text for a plausible reference → link both ways
                 │
                 → codeKind + relatedSectionIds attached to each Section
                      → kind badge + related-section chips in the UI
```

## Worth understanding, not obvious from a skim

- **The classification heuristic is intentionally loose, not an exact per-language mapping.** Tree-sitter grammars name their nodes differently per language (Dart, JS, TS, and Python each have their own node-type vocabulary), and building an exact mapping for all of them would be a lot of per-grammar work. Instead, `code_analysis.dart` matches node types by substring (`"function"`, `"method"`, `"class"`, `"variable"`, `"assignment"`) — good enough to be a useful label most of the time, not guaranteed correct. This never hides or blocks anything, so getting it wrong occasionally is a low-cost mistake.
- **Relationship detection is name-matching, not real call-graph analysis.** "Does this other section's text contain this identifier as a whole word" is a much cruder check than resolving actual call sites — a common name can produce a false link, and a renamed-on-both-ends call could be missed if the diff hunk boundaries don't include it. Treat the related-section chips as a suggestion for review order, not a guarantee.
- **This only works for public repos right now.** `GitHubAppAdapter` (the private-repo path) doesn't populate `rawContentUrl` yet, so private-repo PRs load and review normally, just without classification/relationship data. Extending this is a natural fast-follow, not done here.
- **Verifying this in a real browser turned out to be the hardest part of this change**, harder than the feature itself. Driving headless Chrome by hand in this environment repeatedly hung or crashed for unrelated reasons (background Google-service network calls during startup, a sandbox/allocator conflict, mojo/compositor errors specific to Chrome's newer headless mode) — none of it related to DiffState's code. One attempt at working around it ended up killing the real, long-running Chrome browser window on the machine this was built on (confirmed no actual data was lost, but it was a genuine mistake, worth recording so it isn't repeated the same way). Given that, this PR verifies the classification/relationship logic with real Dart unit tests instead (`app/test/tree_sitter/code_analysis_test.dart`, 10 cases covering definition-finding, enclosing-range selection, and reference-matching) rather than a full end-to-end browser run. The tree-sitter parsing pipeline itself (loading the WASM grammar, parsing real source) was already verified working end-to-end in the browser in the previous PR (#7's follow-up commit) and wasn't changed here beyond the `SyntaxNode` file split, which is a pure refactor.

## What was actually tested

- `dart analyze` clean across the whole app.
- `dart test test/tree_sitter/code_analysis_test.dart` — 10/10 passing, covering:
  - finding a top-level function and a nested class+method, each labeled correctly
  - skipping declarations with no name
  - classifying variable declarations and assignments as "variable"
  - preferring the innermost enclosing definition when ranges nest
  - falling back correctly when nothing or only one thing encloses a line
  - word-boundary reference matching (confirms a short name like "total" doesn't false-positive match inside "calculateTotal")
- **Not tested**: the full pipeline against a real PR in a real browser (see above) — `analyzeChangedFiles()`'s orchestration (fetching, parsing multiple files, and combining results across files) is exercised by `dart analyze` and code review, but not by an automated or manual browser run in this PR. Worth doing manually before relying on this feature's output, and worth revisiting with a safer verification approach (e.g. `package:test`'s managed browser platform, or a real user testing it live) rather than hand-driven headless Chrome.
