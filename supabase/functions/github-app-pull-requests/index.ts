// Lists every open pull request in one repo through SapphireAI's GitHub App
// installation -- the private-repo equivalent of GitHubAdapter's public,
// unauthenticated fetch (app/lib/adapters/github_adapter.dart). The
// frontend has already been calling this (app/lib/adapters/
// github_app_pull_request_feed.dart) since before this function existed,
// falling back to an "install SapphireAI" prompt in the meantime.
//
// The App JWT / installation-token handshake lives in ../_shared -- this
// file only does the part specific to listing pull requests.
//
// Relies on Supabase's own "Verify JWT" setting (on by default for new
// functions) to reject anyone who isn't signed in to SapphireAI before
// this code even runs — no need to re-check that here.

import { corsHeaders, getInstallationToken, GITHUB_APP_INSTALL_URL, jsonResponse } from '../_shared/github_app.ts';

function validRepositoryPart(value: unknown): value is string {
  return typeof value === 'string' && value.length > 0 && value.length <= 100 && /^[A-Za-z0-9_.-]+$/.test(value);
}

type GitHubPullRequest = {
  number: number;
  title: string;
  updated_at: string;
  user: { login: string };
  requested_reviewers?: { login: string }[];
};

async function fetchOpenPullRequests(installationToken: string, owner: string, repo: string) {
  const pullRequests = [];
  let page = 1;

  while (true) {
    const res = await fetch(
      `https://api.github.com/repos/${owner}/${repo}/pulls?state=open&sort=updated&direction=desc&per_page=100&page=${page}`,
      { headers: { Authorization: `Bearer ${installationToken}`, Accept: 'application/vnd.github+json' } },
    );
    if (!res.ok) throw new Error(`GitHub API error ${res.status}: ${await res.text()}`);

    const batch = (await res.json()) as GitHubPullRequest[];
    pullRequests.push(
      ...batch.map((item) => ({
        number: item.number,
        title: item.title,
        updatedAt: item.updated_at,
        authorLogin: item.user.login,
        requestedReviewerLogins: (item.requested_reviewers ?? []).map((reviewer) => reviewer.login),
      })),
    );

    if (batch.length < 100) break; // last page
    page += 1;
  }

  return pullRequests;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return jsonResponse({ error: 'method_not_allowed' }, 405);
  }

  let owner: string, repo: string;
  try {
    const body = await req.json();
    if (!validRepositoryPart(body.owner) || !validRepositoryPart(body.repo)) {
      throw new Error('invalid repository');
    }
    owner = body.owner;
    repo = body.repo;
  } catch {
    return jsonResponse({ error: 'Expected valid { owner, repo } values in the request body.' }, 400);
  }

  try {
    const installationToken = await getInstallationToken(owner, repo);
    if (installationToken == null) {
      return jsonResponse({ error: 'not_installed', installUrl: GITHUB_APP_INSTALL_URL }, 404);
    }

    const pullRequests = await fetchOpenPullRequests(installationToken, owner, repo);
    return jsonResponse({ pullRequests });
  } catch (e) {
    return jsonResponse({ error: String(e) }, 500);
  }
});
