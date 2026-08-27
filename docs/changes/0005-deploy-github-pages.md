# PR #5: Deploy the app to GitHub Pages

## What problem this solves

The app only ever ran on `localhost:8080`, via your own machine's `webdev serve`. That meant the browser extension's "Review in DiffState" button only worked while your dev server happened to be running — close the terminal, and the button leads nowhere. This PR gives the app a real, always-on URL.

## What changed

**`.github/workflows/deploy.yml`** — a GitHub Actions workflow that runs automatically every time something in `app/` changes on `master`:
1. Checks out the repo, installs Dart.
2. Runs `webdev build --release` — this is the "real" production build (as opposed to `webdev serve`, which is the dev-mode server we've been using this whole time). It compiles the Dart code down to optimized JavaScript.
3. Copies out just the three files the app actually needs to run (`index.html`, `main.dart.js`, `styles.css`) into a clean folder. The raw build output also contains a bunch of unrelated dev-tooling files (docs, config for packages we only use during development) that `build_web_compilers` copies along for the ride but the deployed app never touches — those get left behind.
4. Uploads that clean folder to GitHub Pages.

**GitHub Pages itself** was enabled on the repo (via `gh api`, `build_type: workflow`) — this tells GitHub "serve whatever this Actions workflow uploads," rather than the older method of serving directly from a branch.

**`extension/content.js`** — the hardcoded `localhost:8080` is now the real deployed URL: `https://akhilsrivatsa.github.io/diffstate`.

## How it fits together

Push to `master` → workflow runs → builds and deploys → the extension's button (and anyone visiting the URL directly) now points at a real, always-available site instead of your laptop.

## What's still manual (not fixed by this PR)

**Supabase's Redirect URLs allowlist** needs the new deployed URL added, the same way we had to loosen it for the `test_auth.html` throwaway page earlier — this is a dashboard setting, not something in the codebase, so it needs to be done by hand: Authentication → URL Configuration → add `https://akhilsrivatsa.github.io/diffstate/**`. Sign-in will fail on the deployed site until this is done.

## What was actually tested

- Built locally first (`webdev build --release`) to confirm it produces a real, working bundle before wiring up the automated version — caught that an earlier attempt was accidentally reusing a stale dev-mode build daemon and producing debug output instead of a real production build; killed that process and rebuilt clean.
- Not yet tested: the actual GitHub Actions run and live deployed site — that only happens once this PR reaches `master`, since the workflow is scoped to that branch.
