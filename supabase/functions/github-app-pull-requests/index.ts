// Lists every open pull request in one repo through DiffState's GitHub App
// installation -- the private-repo equivalent of GitHubAdapter's public,
// unauthenticated fetch (app/lib/adapters/github_adapter.dart). The
// frontend has already been calling this (app/lib/adapters/
// github_app_pull_request_feed.dart) since before this function existed,
// falling back to an "install DiffState" prompt in the meantime.
//
// Contract matches what the frontend already expects -- see frontend.md's
// "Pull request feed contracts" and BACKEND.md's Edge Function section.
//
// Relies on Supabase's own "Verify JWT" setting (on by default for new
// functions) to reject anyone who isn't signed in to DiffState before
// this code even runs — no need to re-check that here.

import { corsHeaders, getInstallationToken, GITHUB_APP_INSTALL_URL, jsonResponse } from '../_shared/github_app.ts';

interface PullRequestSummary {
  number: number;
  title: string;
  updatedAt: string;
  authorLogin: string;
  requestedReviewerLogins: string[];
}

async function fetchOpenPullRequests(
  installationToken: string,
  owner: string,
  repo: string,
): Promise<PullRequestSummary[]> {
  const pullRequests: PullRequestSummary[] = [];
  let page = 1;

  while (true) {
    const res = await fetch(
      `https://api.github.com/repos/${owner}/${repo}/pulls?state=open&sort=updated&direction=desc&per_page=100&page=${page}`,
      { headers: { Authorization: `Bearer ${installationToken}`, Accept: 'application/vnd.github+json' } },
    );
    if (!res.ok) throw new Error(`GitHub API error ${res.status}: ${await res.text()}`);

    const batch = await res.json();
    for (const pr of batch) {
      pullRequests.push({
        number: pr.number,
        title: pr.title,
        updatedAt: pr.updated_at,
        authorLogin: pr.user.login,
        requestedReviewerLogins: (pr.requested_reviewers ?? []).map((reviewer: { login: string }) => reviewer.login),
      });
    }

    if (batch.length < 100) break; // last page
    page += 1;
  }

  return pullRequests;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { headers: corsHeaders });
  }

  let owner: string, repo: string;
  try {
    const body = await req.json();
    owner = body.owner;
    repo = body.repo;
    if (!owner || !repo) throw new Error('missing fields');
  } catch {
    return jsonResponse({ error: 'Expected { owner, repo } in the request body.' }, 400);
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
