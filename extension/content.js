// Injects a floating "Review in DiffState" button on GitHub PR pages,
// linking out to the DiffState app for that PR. No other logic lives
// here — no auth, no data fetching, just detecting a PR page and
// building a link.
(function () {
  // TODO: point this at the deployed app once one exists.
  const APP_URL = 'http://localhost:8080';

  function parsePrFromUrl() {
    const match = location.pathname.match(/^\/([^/]+)\/([^/]+)\/pull\/(\d+)/);
    if (!match) return null;
    return { owner: match[1], repo: match[2], number: match[3] };
  }

  function removeButton() {
    const existing = document.getElementById('diffstate-launch-button');
    if (existing) existing.remove();
  }

  function injectButton(pr) {
    if (document.getElementById('diffstate-launch-button')) return; // already there

    const button = document.createElement('a');
    button.id = 'diffstate-launch-button';
    button.className = 'diffstate-launch-button';
    button.textContent = 'Review in DiffState';
    const params = new URLSearchParams({ owner: pr.owner, repo: pr.repo, pr: pr.number });
    button.href = `${APP_URL}/?${params.toString()}`;
    button.target = '_blank';
    button.rel = 'noopener';
    document.body.appendChild(button);
  }

  function sync() {
    const pr = parsePrFromUrl();
    if (pr) {
      injectButton(pr);
    } else {
      removeButton();
    }
  }

  // GitHub navigates between pages client-side (no full reload), so this
  // script only runs once per real page load otherwise. Poll for URL
  // changes to catch navigating between PRs, or off a PR page entirely,
  // without depending on GitHub's internal navigation events.
  let lastPath = null;
  setInterval(() => {
    if (location.pathname !== lastPath) {
      lastPath = location.pathname;
      sync();
    }
  }, 500);

  sync();
})();
